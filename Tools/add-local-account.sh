#!/bin/bash
# 手元で立てた検証用のサーバーでアクセストークンを作り、シミュレーターのSciaに`scia-debug://add-account`で渡して、そのアカウントを足して開く。
# ログイン画面（ASWebAuthenticationSessionでのメールアドレスとパスワードの入力）を通さずに済ませるため。デバッグ版のSciaだけが受け付ける。
# 使い方:
#   Tools/add-local-account.sh '<端末>' <サーバーのURL> <ユーザー名> (--container <webのコンテナ> | --password <パスワード>) [--cacert <CAのpem>]
#   --container: Mastodon系（Mastodon、kmyblue、Fedibirdなど）。`grant_type=password`を受け付けないので、webのコンテナで`rails runner`を走らせ、登録したアプリのトークンを作る。
#   --password: Pleroma・Akkoma。`grant_type=password`でトークンを取る。ユーザー名はニックネームかメールアドレス。
#   --cacert: サーバーの証明書を出したCA。mkcertなどで作った証明書のときに渡す。
# 例:
#   Tools/add-local-account.sh 'Scia 1' https://kmyblue.localhost you --container probe-kmyblue-web-1 --cacert <サーバーのディレクトリ>/ca/rootCA.pem
set -euo pipefail

fail() {
    echo "add-local-account: $*" >&2
    exit 1
}

[[ $# -ge 3 ]] || fail "使い方: Tools/add-local-account.sh '<端末>' <サーバーのURL> <ユーザー名> (--container <webのコンテナ> | --password <パスワード>) [--cacert <CAのpem>]"
device=$1
instance=${2%/}
username=$3
shift 3
container=""
password=""
curl_ca=()
while [[ $# -gt 0 ]]; do
    case $1 in
        --container) container=${2:?}; shift 2 ;;
        --password) password=${2:?}; shift 2 ;;
        --cacert) curl_ca=(--cacert "${2:?}"); shift 2 ;;
        *) fail "知らない引数: $1" ;;
    esac
done
[[ -n $container || -n $password ]] || fail "--containerか--passwordのどちらかを渡す"
[[ -z $container || -z $password ]] || fail "--containerと--passwordは同時に渡さない"

json_field() {
    python3 -I -c 'import json,sys; print(json.load(sys.stdin)[sys.argv[1]])' "$1"
}

# アプリがログインで登録するのと同じ名前とスコープ（OAuthClient.Configuration）。
scopes="read write"
app=$(curl -sS --fail-with-body ${curl_ca[@]+"${curl_ca[@]}"} -X POST "$instance/api/v1/apps" \
    --form-string "client_name=Scia" \
    --form-string "redirect_uris=urn:ietf:wg:oauth:2.0:oob" \
    --form-string "scopes=$scopes") || fail "アプリを登録できなかった: $app"
client_id=$(json_field client_id <<<"$app")
client_secret=$(json_field client_secret <<<"$app")

if [[ -n $container ]]; then
    # 値はコマンドラインではなく環境変数で渡し、Rubyの文字列に埋め込まない。
    output=$(docker exec -e SCIA_CLIENT_ID="$client_id" -e SCIA_USERNAME="$username" "$container" \
        bin/rails runner '
            app = Doorkeeper::Application.find_by!(uid: ENV.fetch("SCIA_CLIENT_ID"))
            user = Account.find_local!(ENV.fetch("SCIA_USERNAME")).user
            token = Doorkeeper::AccessToken.create!(application: app, resource_owner_id: user.id, scopes: app.scopes.to_s)
            puts "SCIA_TOKEN=#{token.token}"
        ' 2>&1) || fail "トークンを作れなかった: $output"
    token=$(sed -n 's/^SCIA_TOKEN=//p' <<<"$output")
    [[ -n $token ]] || fail "rails runnerの出力にトークンがない: $output"
else
    response=$(curl -sS --fail-with-body ${curl_ca[@]+"${curl_ca[@]}"} -X POST "$instance/oauth/token" \
        --form-string "grant_type=password" \
        --form-string "username=$username" \
        --form-string "password=$password" \
        --form-string "client_id=$client_id" \
        --form-string "client_secret=$client_secret" \
        --form-string "scope=$scopes") || fail "トークンを取れなかった: $response"
    token=$(json_field access_token <<<"$response")
fi

url=$(python3 -I -c '
import sys, urllib.parse
instance, token, client_id, client_secret = sys.argv[1:5]
print("scia-debug://add-account?" + urllib.parse.urlencode({"instance": instance, "token": token, "client_id": client_id, "client_secret": client_secret}))
' "$instance" "$token" "$client_id" "$client_secret")
"$(dirname "$0")/run" sim open "$device" "$url"
echo "add-local-account: $username を $device に送った"
