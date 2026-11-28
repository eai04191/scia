#!/bin/bash
# agentがシミュレーターを見るための道具。画像を小さく撮り、画面が止まってから撮り、画面の要素を文字で取り出す。
# 使い方:
#   Tools/sim.sh shot '<端末>' [--width <px>] [--crop <x>,<y>,<w>,<h>] [--out <ファイル>] [--full <ファイル>] [--no-settle] [--display <画面>]
#     画面が止まるまで待ってから撮り、縮小したJPEGのパスを出す。端の帯（ステータスバーとホームインジケーター）のほかが一色のコマ（起動中でアプリがまだ描いていない）は止まったとみなさず、上限まで一色なら「何も描かれていない」と出す。--no-settleでは調べない。--widthの既定は端末のポイント幅で、画像の1pxがタップの1ptになる。
#     --cropはポイントで指定し、切り出した範囲だけを同じ倍率で出す（座標は切り出した左上からになる）。
#     --fullを付けると、ユーザーに送るための原寸のPNGも残す。
#     画面が2つある端末（Scia Duo）では主の画面（primary）を撮る。ほかの画面は--displayに`simctl io`が受け付ける名前か番号で渡す。
#   Tools/sim.sh drag <x1> <y1> <x2> <y2>
#     慣性を残さずに止まるドラッグの点の並びを、シミュレーターのツールのtouch_pathのpointsに渡せるJSONで出す。
#     ツールのtouch_pathは同じ座標の点を「動いた」として送らないため、最後に同じ点を並べても離した瞬間の速さが残り、慣性で流れる。
#     そこで、終点で0.5ptずつ揺らして速さを0にしてから離す。最初の一歩（20pt）は、スクロールが始まるまでの遊びに吸われるので、
#     Dだけスクロールしたいときは、指をD+20pt動かす。
#   Tools/sim.sh dump '<端末>'
#     起動済みのアプリに`scia-debug://dump`を送り、画面にある要素の名前と枠（ポイント）を出す。
#     アプリの中で、アニメーションとスクロールの慣性が止まるのを待ってから書き出すので、操作の直後に呼んでよい。
#   Tools/sim.sh open '<端末>' <URL>
#     アプリにURLを送る。アプリが動いていなければ起動し、`scia-debug://dump`に応えるまで送り直して待ってからURLを送る。
#     起動した直後のアプリは、届いたURLを受け取らずに捨てることがあるため。上限（OPEN_TIMEOUT、既定30秒）を過ぎても応えなければ失敗する。
#   Tools/sim.sh reset '<端末>'
#     アプリを終了し、アプリの設定（設定、チューニング、デバッグ用の値）を既定に戻す。端末を割り当てられたときに走らせ、
#     前に使ったスレッドが確かめのために変えた値を持ち込まない。アカウントの並びと使うアカウント、アカウントやサーバーごとに保存した値は残す。
#   Tools/sim.sh busy '<端末>'
#     その端末の名前かUDIDをコマンドラインに含む処理（make test、xcodebuild、simctl、録画など）を探し、どのworktreeのスレッドが起動したかを出す。
#     ターンを返したあともバックグラウンドの処理は走り続けるので、止まっているスレッドの端末を取る前に、使っている処理が残っていないかを確かめる。
#     シミュレーターのツールのタップやスワイプは1回ずつで終わり、処理として残らないので、ここには出ない。
#   Tools/sim.sh acquire [--wait <秒>] ['<端末>']
#     このworktreeに端末を貸す。端末を省くと番号の端末（Scia 1〜）から貸し、ほかの貸し借りする端末（Scia iPad 1、Scia Duoなど）は名指ししたときだけ貸す。空きがなければ空くまで待ち（既定は540秒、0なら上限なく待つ）、電源が切れていれば起動して、借りた端末と状態を「Scia 2 ready」の形で出す。
#     readyなら、前にこのworktreeが設定を戻してビルドを入れ、そのあと誰も借りていない。claimedなら、ほかのworktreeが使ったあとか、前に入れ終えないまま返した端末。
#     返した端末でも、ほかのworktreeが残したバックグラウンドの処理（make test、録画など）が走っていれば貸さない。前にこのworktreeがreadyにした端末が空いていれば、それを先に貸す。
#     すでに借りていれば同じ端末を延ばす。端末を省いたときは、名指しで借りた端末を持たせたまま、番号の端末を借りるか延ばす。別の端末を名指しすると、借りていた端末は返す。貸し出しは30分で切れるので、長く使うときはacquireし直す。待っても空かなければ終了コード75で終わる。
#     make testがテストを走らせている端末は、テストを起動したのがこのworktreeでも、延ばさずに失敗する。shot、ctlなど端末を受け取るほかの操作も、テストの間は失敗する。
#   Tools/sim.sh release [--numbered]
#     このworktreeが借りている端末を返す。
#     --numberedを付けると、番号の端末だけを返す。make testの入口が、自分で借りた端末だけを返すのに使う。
#   Tools/sim.sh ready '<端末>'
#     借りた端末に、設定を戻して自分のビルドを入れ終えたことを記録する。
#   Tools/sim.sh status
#     端末ごとの借り手、最後にビルドを入れたworktree、使っている処理の数を出す。
#   Tools/sim.sh leased ['<端末>' | --numbered]
#     make testなどが走らせる端末を出す。端末を省くと、このworktreeが借りている端末を出し、借りていなければ失敗する。
#     番号の端末と名指しで借りた端末の両方を借りていれば、番号の端末を出す。--numberedを付けると、番号の端末だけから探す。
#     貸し借りする端末（Scia 1〜、Scia iPad 1〜、Scia Duo）を渡したときは、このworktreeが借りていなければ失敗する。借りずに走らせると、ほかのスレッドが入れたビルドを入れ替えてしまうため。
#     貸し借りしない端末（機種ごとに作った一時的な端末など）は、そのまま出す。
#   Tools/sim.sh ctl '<端末>' <simctlの操作> [引数...]
#     借りているかを確かめてから、`xcrun simctl <操作> '<端末>' <引数...>`を走らせる。
#     simctlは名前を渡せばどの端末にも届くので、借りた端末を確かめずに別の名前を書くと、ほかのスレッドの端末を触ってしまうため。
#     端末は名前で書く。UDID、booted、allは、借りている端末かを確かめられないので受け付けない。貸し借りしない端末は、そのまま通す。
#     端末は、いつも操作のすぐ後ろに置く。simctlが端末の前に受け取るオプション（`launch --console`、`launch -a arm64`など）は使えない。
#     オプションの値を端末と取り違えて、確かめていない端末に届くのを避けるため。
#     引数にほかの貸し借りの端末を書いたとき（`erase`や`delete`は端末をいくつも受け取る）は、それも借りていなければ止める。
#   Tools/sim.sh axe '<端末>' <操作> [引数...]
#     借りた端末の名前をUDIDへ変換し、AXeでタップ・スワイプなどを送る。--udidはここで付けるので渡さない。
#   shot、dump、open、reset、ctl、axeは、このworktreeが借りている端末にしか使えない。
set -euo pipefail

BUNDLE_ID=net.mizle.scia
# 画面が止まったとみなすまでの上限。動画の再生中など、止まらない画面ではこの時間で諦めて、止まっていないと出す。
SETTLE_TIMEOUT=${SETTLE_TIMEOUT:-6}
# openが、起動したアプリが応えるのを待つ上限。
OPEN_TIMEOUT=${OPEN_TIMEOUT:-30}

fail() {
    echo "sim.sh: $*" >&2
    exit 1
}

# 呼び出しごとに別のフォルダーを作る。別のスレッドが別の端末で同時に撮っても、画像を取り違えないようにする。
# 出した画像は後から読むので消さない。TMPDIRの中なので、OSが古いものを片付ける。
work_dir() {
    local dir="${TMPDIR:-/tmp}"; dir="${dir%/}/scia-sim"
    mkdir -p "$dir"
    mktemp -d "$dir/$(date +%H%M%S).XXXX"
}

# 端末の種類の識別子（com.apple.CoreSimulator.SimDeviceType.iPhone-Duoなど）。
device_type() {
    local type_id
    type_id=$(xcrun simctl list devices -j | /usr/bin/python3 -I -c '
import json, sys
name = sys.argv[1]
for devices in json.load(sys.stdin)["devices"].values():
    for d in devices:
        if d["name"] == name or d["udid"] == name:
            print(d["deviceTypeIdentifier"]); sys.exit()
' "$1")
    [ -n "$type_id" ] || fail "端末が見つからない: $1"
    echo "$type_id"
}

# 端末の画面の倍率（ポイントあたりのピクセル）。端末の種類のprofile.plistから読む。
screen_scale() {
    local sim=$1 type_id bundle
    type_id=$(device_type "$sim")
    bundle=$(xcrun simctl list devicetypes -j | /usr/bin/python3 -I -c '
import json, sys
for t in json.load(sys.stdin)["devicetypes"]:
    if t["identifier"] == sys.argv[1]:
        print(t["bundlePath"]); sys.exit()
' "$type_id")
    [ -n "$bundle" ] || fail "端末の種類が見つからない: $type_id"
    /usr/bin/python3 -I -c '
import plistlib, sys
def find(node):
    if isinstance(node, dict):
        if "ArtworkDeviceScaleFactor" in node:
            return node["ArtworkDeviceScaleFactor"]
        node = list(node.values())
    if isinstance(node, list):
        for child in node:
            found = find(child)
            if found is not None:
                return found
with open(sys.argv[1], "rb") as f:
    scale = find(plistlib.load(f))
if scale is None:
    sys.exit("ArtworkDeviceScaleFactorがない")
print(int(scale))
' "$bundle/Contents/Resources/capabilities.plist"
}

# 画面が2つある端末（Scia Duoは外側と内側）では、simctlが撮る画面を選べずに失敗するので、いつも画面を指定する。
# 既定のprimaryは、どの端末にもある主の画面。ほかの画面は、shotの--displayで`simctl io`が受け付ける名前か番号を渡す。
SHOT_DISPLAY=primary
capture() {
    xcrun simctl io "$1" screenshot --display="$SHOT_DISPLAY" --type=png "$2" >/dev/null 2>&1 || fail "撮影できない: ${1}（画面: ${SHOT_DISPLAY}）"
}

# 縮小した画像のハッシュと、何も描かれていないかを「<ハッシュ> blank|drawn」で出す。
# 時計の数字の変化などの細かい差を無視するため、小さくしてから比べる。圧縮のないBMPにすると、標準のPythonで画素を読める。
# 何も描かれていないとみなすのは、次のどちらか。
# - 端の帯を外した残りが一色。上下は8%ずつ外し、ステータスバーとホームインジケーターを除く。左右は、iPadの画面の縁の1pxを除くため2%ずつ外す。
#   第2引数にsideを渡したとき（iPhone Duo）は、縦長のコマの右20%も外す。閉じたときの外側の画面は、右の端にステータスバーが縦に並ぶため。横向きにするとステータスバーが出ず、開いたときの内側の画面は横長。
# - 画面でいちばん大きい一色の長方形が、端から5%より内側に収まり、画面の15%以上を占める。iPadのウインドウ表示では、空のウィンドウの周りに壁紙が写り、画面全体は一色にならない。
#   測ったときは、描き終えた画面のいちばん大きい一色の長方形は画面の10%以下か、端に触れていた。空のウィンドウは22%だった。
#   中身が一色のまま描き終えたウィンドウも、何も描かれていないとみなす。
inspect_frame() {
    local small="$1.small.bmp" side_status_bar=${2:-}
    sips -Z 96 -s format bmp "$1" --out "$small" >/dev/null 2>&1 || return 1
    /usr/bin/python3 -I -c '
import hashlib, struct, sys
data = open(sys.argv[1], "rb").read()
offset, = struct.unpack_from("<I", data, 10)
width, height, _, bpp = struct.unpack_from("<iiHH", data, 18)
size = bpp // 8
stride = (width * size + 3) // 4 * 4
rows = abs(height)
# 高さが正なら下の行から並ぶ。取り違えると上の帯が残り、時計やバッテリーの色が数に入る。
order = range(rows) if height < 0 else range(rows - 1, -1, -1)
pixels = [[data[offset + r * stride + x * size: offset + r * stride + (x + 1) * size] for x in range(width)] for r in order]

def single_color_inside_bands():
    left, my = round(width * 0.02), round(rows * 0.08)
    right = width - (round(width * 0.2) if sys.argv[2] == "side" and rows > width else left)
    return len({pixel for line in pixels[my:rows - my] for pixel in line[left:right]}) <= 1

def blank_window():
    # いちばん大きい一色の長方形を、行ごとのヒストグラムで求める。
    heights = [0] * width
    best, bounds = 0, None
    for y, line in enumerate(pixels):
        for x in range(width):
            heights[x] = heights[x] + 1 if y and pixels[y - 1][x] == line[x] else 1
        x = 0
        while x < width:
            end = x
            while end < width and line[end] == line[x]:
                end += 1
            stack = []
            for i in range(x, end + 1):
                current = heights[i] if i < end else 0
                left = i
                while stack and stack[-1][1] >= current:
                    left, h = stack.pop()
                    if h * (i - left) > best:
                        best, bounds = h * (i - left), (left, y + 1 - h, i, y + 1)
                stack.append((left, current))
            x = end
    x0, y0, x1, y1 = bounds
    inside = x0 >= width * 0.05 and x1 <= width * 0.95 and y0 >= rows * 0.05 and y1 <= rows * 0.95
    return inside and best >= width * rows * 0.15

print(hashlib.md5(data).hexdigest(), "blank" if single_color_inside_bands() or blank_window() else "drawn")
' "$small" "$side_status_bar"
}

# 続けて撮った2枚が同じになるまで撮り直す。何も描かれていないコマは、同じでも止まったとみなさない。
# 最後に撮ったファイルのパスを残し、止まったら0、上限まで変わり続けたら1、上限まで何も描かれていなければ2を返す。
settle() {
    local sim=$1 out=$2 previous="" current state started side_status_bar=""
    [ "$(device_type "$sim")" != com.apple.CoreSimulator.SimDeviceType.iPhone-Duo ] || side_status_bar=side
    started=$(date +%s)
    while true; do
        capture "$sim" "$out"
        read -r current state <<<"$(inspect_frame "$out" "$side_status_bar")"
        [ -n "$state" ] || fail "撮ったコマを調べられない: $out"
        if [ "$current" = "$previous" ] && [ "$state" = drawn ]; then
            return 0
        fi
        if [ $(( $(date +%s) - started )) -ge "$SETTLE_TIMEOUT" ]; then
            [ "$state" = drawn ] && return 1 || return 2
        fi
        previous=$current
    done
}

command_shot() {
    local sim=$1
    shift
    require_lease "$sim"
    local width="" crop="" out="" full="" do_settle=1
    while [ $# -gt 0 ]; do
        case $1 in
            --width) width=$2; shift 2 ;;
            --crop) crop=$2; shift 2 ;;
            --out) out=$2; shift 2 ;;
            --full) full=$2; shift 2 ;;
            --no-settle) do_settle=0; shift ;;
            --display) SHOT_DISPLAY=$2; shift 2 ;;
            *) fail "知らない引数: $1（保存先は--out、原寸の保存先は--fullで指定する）" ;;
        esac
    done
    local dir raw scale stable="止まった" started
    dir=$(work_dir)
    raw="$dir/raw.png"
    started=$(/usr/bin/python3 -I -c 'import time; print(time.time())')
    if [ $do_settle = 1 ]; then
        local status=0
        settle "$sim" "$raw" || status=$?
        case $status in
            1) stable="止まっていない（${SETTLE_TIMEOUT}秒で諦めた）" ;;
            2) stable="何も描かれていない（${SETTLE_TIMEOUT}秒で諦めた）" ;;
        esac
    else
        capture "$sim" "$raw"
        stable="待っていない"
    fi
    [ -z "$full" ] || cp "$raw" "$full"
    scale=$(screen_scale "$sim")
    local pixel_width pixel_height
    pixel_width=$(sips -g pixelWidth "$raw" | awk '/pixelWidth/ {print $2}')
    pixel_height=$(sips -g pixelHeight "$raw" | awk '/pixelHeight/ {print $2}')
    local point_width=$(( pixel_width / scale )) point_height=$(( pixel_height / scale ))
    local source=$raw origin="0,0"
    if [ -n "$crop" ]; then
        local x y w h
        IFS=, read -r x y w h <<<"$crop"
        source="$dir/crop.png"
        sips -c $(( h * scale )) $(( w * scale )) --cropOffset $(( y * scale )) $(( x * scale )) "$raw" --out "$source" >/dev/null
        point_width=$w
        point_height=$h
        origin="$x,$y"
    fi
    [ -n "$width" ] || width=$point_width
    [ -n "$out" ] || out="$dir/shot.jpg"
    sips -s format jpeg -s formatOptions 70 --resampleWidth "$width" "$source" --out "$out" >/dev/null
    local ratio elapsed
    ratio=$(/usr/bin/python3 -I -c "print(round($point_width / $width, 3))")
    elapsed=$(/usr/bin/python3 -I -c "import time; print(round(time.time() - $started, 1))")
    echo "$out"
    echo "画面: ${stable}（${elapsed}秒） 画像: ${width}px幅 画像の1px = ${ratio}pt 左上 = (${origin})pt"
    [ -z "$full" ] || echo "原寸: $full"
}

command_dump() {
    local sim=$1 container file deadline
    require_lease "$sim"
    # アプリは起動時に、この設定を見てアクセシビリティの要素を作るかを決める。ないとボタンやタブの名前が取れない。
    # VoiceOverは動かないが、要素を作るぶんアプリが少し重くなるので、hitchを測るときは`defaults delete`で外す。
    if [ "$(xcrun simctl spawn "$sim" defaults read com.apple.Accessibility ApplicationAccessibilityEnabled 2>/dev/null)" != 1 ]; then
        xcrun simctl spawn "$sim" defaults write com.apple.Accessibility ApplicationAccessibilityEnabled -bool true
        fail "アクセシビリティの要素を作る設定を入れた。アプリを起動し直してからもう一度dumpする"
    fi
    container=$(xcrun simctl get_app_container "$sim" "$BUNDLE_ID" data 2>/dev/null) || fail "アプリが入っていない: $sim"
    file="$container/Documents/AgentDump/screen.txt"
    rm -f "$file"
    xcrun simctl openurl "$sim" 'scia-debug://dump'
    # アプリは画面が止まるのを最大5秒待ってから書き出す。
    deadline=$(( $(date +%s) + 8 ))
    while [ ! -f "$file" ]; do
        [ "$(date +%s)" -lt "$deadline" ] || fail "書き出されない。アプリが起動していないか、デバッグビルドでない"
        sleep 0.1
    done
    cat "$file"
}

command_open() {
    [ $# -eq 2 ] || fail "使い方: Tools/sim.sh open '<端末>' <URL>"
    local sim=$1 url=$2 container file deadline resend
    require_lease "$sim"
    # grep -qは一致した時点で読むのをやめ、書き手がSIGPIPEで落ちてpipefailで失敗になるので、最後まで読ませる。
    if ! xcrun simctl spawn "$sim" launchctl list 2>/dev/null | grep -F "UIKitApplication:$BUNDLE_ID[" >/dev/null; then
        xcrun simctl launch "$sim" "$BUNDLE_ID" >/dev/null || fail "アプリを起動できない: $sim"
        container=$(xcrun simctl get_app_container "$sim" "$BUNDLE_ID" data 2>/dev/null) || fail "アプリが入っていない: $sim"
        file="$container/Documents/AgentDump/screen.txt"
        rm -f "$file"
        deadline=$(( $(date +%s) + OPEN_TIMEOUT ))
        resend=0
        while [ ! -f "$file" ]; do
            [ "$(date +%s)" -lt "$deadline" ] || fail "起動したアプリが${OPEN_TIMEOUT}秒たっても応えない。デバッグビルドでないか、起動で止まっている"
            # dumpのURLも捨てられることがあるので、3秒ごとに送り直す。
            if [ "$(date +%s)" -ge "$resend" ]; then
                xcrun simctl openurl "$sim" 'scia-debug://dump' 2>/dev/null || fail "scia-debug://を受け付けない。デバッグビルドを入れる"
                resend=$(( $(date +%s) + 3 ))
            fi
            sleep 0.1
        done
    fi
    xcrun simctl openurl "$sim" "$url"
}

# 既定に戻す設定のキーの頭。アカウントの並び（accounts.）や、アカウントとサーバーごとに保存した値（account.、server.）は、確かめのために変える設定ではないので残す。
RESET_KEY_PREFIXES='settings. tuning. tuningPanel. debug.'

command_reset() {
    [ $# -eq 1 ] || fail "使い方: Tools/sim.sh reset '<端末>'"
    local sim=$1 container domain keys key
    require_lease "$sim"
    container=$(xcrun simctl get_app_container "$sim" "$BUNDLE_ID" data 2>/dev/null) || fail "アプリが入っていない: $sim"
    # 動いているアプリは、保持している値を書き戻すことがあるので、先に終了する。
    xcrun simctl terminate "$sim" "$BUNDLE_ID" >/dev/null 2>&1 || true
    domain="$container/Library/Preferences/$BUNDLE_ID"
    if [ ! -f "$domain.plist" ]; then
        echo "設定はまだない: $sim"
        return
    fi
    # JSONに直さずにplistのまま読む。アカウントごとに保存した値にはData型があり、`plutil -convert json`はそれで失敗する。
    keys=$(/usr/bin/python3 -I -c '
import plistlib, sys
prefixes = tuple(sys.argv[2].split())
with open(sys.argv[1], "rb") as f:
    for key in plistlib.load(f):
        if key.startswith(prefixes):
            print(key)
' "$domain.plist" "$RESET_KEY_PREFIXES")
    # plistのファイルを直接書き換えると、端末のcfprefsdがキャッシュしている値で書き戻されるので、端末の中のdefaultsで消す。
    # ドメインはアプリのコンテナの中のパスで渡す。`net.mizle.scia`で渡すと、コンテナの外の設定を指してアプリに届かない。
    while IFS= read -r key; do
        [ -n "$key" ] || continue
        xcrun simctl spawn "$sim" defaults delete "$domain" "$key"
    done <<< "$keys"
    echo "設定を既定に戻した（$(grep -c . <<< "$keys" || true)個）: $sim"
}

# 端末の名前かUDIDをコマンドラインに含む処理を、1行ずつ出す。2つ目の引数のworktreeから起動したものは除く。
busy_procs() {
    local sim=$1 exclude=$2 device name udid
    # UDIDで渡されても、名前で走らせた処理（make test SIM='Scia 1'など）を拾えるよう、名前とUDIDの両方を引く。
    device=$(xcrun simctl list devices -j | /usr/bin/python3 -I -c '
import json, sys
for devices in json.load(sys.stdin)["devices"].values():
    for d in devices:
        if d["name"] == sys.argv[1] or d["udid"] == sys.argv[1]:
            print(d["udid"], d["name"]); sys.exit()
' "$sim")
    [ -n "$device" ] || fail "端末が見つからない: $sim"
    udid=${device%% *}
    name=${device#* }
    ps -axo pid=,ppid=,command= | /usr/bin/python3 -I -c '
import os, re, subprocess, sys
name, udid, caller, exclude = sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4]
procs = {}
for line in sys.stdin:
    pid, ppid, command = line.strip().split(None, 2)
    procs[int(pid)] = (int(ppid), command)
def ancestors(pid):
    # psがプロセスのリストを取ったあとに親が終わると、親の行がない。そこで止める。
    while pid in procs and procs[pid][0] in procs and pid > 1:
        pid = procs[pid][0]
        yield pid
# 呼び出したスレッドのシェルも端末の名前を含むので、このスクリプトと、その祖先と子孫は数えない。
# psがPythonより先にプロセスのリストを取ると、Python自身はリストにないので、スクリプトのシェルのPIDを渡してもらう。
mine = {caller, *ancestors(caller)}
mine |= {pid for pid in procs if caller in ancestors(pid)}
pattern = re.compile(re.escape(name) + r"(?![0-9])|" + re.escape(udid))
agent = re.compile(r"/claude-code/.*/MacOS/claude ")
app = re.compile(r"^/Applications/Claude\.app/Contents/MacOS/Claude\b")
booted = re.compile(r"^launchd_sim ")
# 貸し借りの操作（空きを待っているacquireなど）は、端末名を引数に持つが、端末を触らない。
bookkeeping = re.compile(r"sim\.sh (acquire|release|ready|status|busy|leased|__[a-z_]+)( |$)")
found = []
for pid, (_, command) in procs.items():
    if pid in mine or not pattern.search(command):
        continue
    # 起動している端末の中のプロセス（launchd_simと、その子のアプリなど）も、パスにUDIDを含むが、スレッドの操作ではない。
    if booted.search(command) or any(booted.search(procs[a][1]) for a in ancestors(pid)):
        continue
    if bookkeeping.search(command):
        continue
    owner = None
    for a in ancestors(pid):
        if agent.search(procs[a][1]):
            owner = a; break
        if app.search(procs[a][1]):
            owner = "app"; break
    # Claudeのアプリ本体が直接起動したもの（シミュレーターのパネルが画面の向きを読むlog streamなど）は、スレッドの操作ではない。
    if owner == "app":
        continue
    # Codexのapp-serverは複数のworktreeで共有される。親ではなく実際の処理のcwdで借り手を調べる。
    out = subprocess.run(["lsof", "-a", "-p", str(pid), "-d", "cwd", "-Fn"], capture_output=True, text=True).stdout
    where = next((l[1:] for l in out.splitlines() if l.startswith("n")), "不明")
    # 元のcheckoutの下にもworktreeがあるので、パスの前方一致ではなく、処理のworktreeで比べる。
    top = subprocess.run(["git", "-C", where, "rev-parse", "--show-toplevel"], capture_output=True, text=True).stdout.strip()
    if exclude and top == exclude:
        continue
    found.append(f"{pid} {where}: {command[:160]}")
if found:
    print("\n".join(found))
' "$name" "$udid" "$$" "$exclude"
}

# 端末でmake testのテスト（test-on-sim）を走らせている処理を出す。借り手のworktreeを問わない。
# make testの入口は、テストを走らせる間も、端末をそれを起動したworktreeに貸したままにする。同じworktreeのスレッドが、
# 裏で走っているテストに気づかずに借り直してアプリを入れ替えると、xcodebuildは入れ替わったアプリでテストを起動し直し、
# 入れ替えたアプリとテストが別々にSciaCoreを読み込んで、関係のないテストが型の取り違えで落ちるため。
running_tests() {
    local procs
    # 端末を触るたびに呼ぶので、テストが走っていなければ、処理の持ち主を調べずに戻る。
    # grep -qが先に終わるとpsが書けずに失敗し、pipefailで走っていないと取り違えるので、psの出力を受け取ってから探す。
    procs=$(ps -axo command=) || return 1
    grep -qE -- "test-o[n]-sim" <<< "$procs" || return 0
    procs=$(busy_procs "$1" "") || return 1
    grep -E -- "test-on-sim .*SIM=" <<< "$procs" || true
}

command_busy() {
    [ $# -eq 1 ] || fail "使い方: Tools/sim.sh busy '<端末>'"
    local found
    found=$(busy_procs "$1" "")
    if [ -n "$found" ]; then
        echo "使っている処理がある: $1"
        echo "$found"
    else
        echo "使っている処理はない: $1"
    fi
}

command_drag() {
    [ $# -eq 4 ] || fail "使い方: Tools/sim.sh drag <x1> <y1> <x2> <y2>"
    /usr/bin/python3 -I -c '
import json, math, sys
x1, y1, x2, y2 = map(float, sys.argv[1:5])
# 1歩20pt、32ms間隔（約600pt/s）。速すぎると、揺らす前に速さが溜まる。
steps = max(1, math.ceil(math.hypot(x2 - x1, y2 - y1) / 20))
points = [{"x": x1, "y": y1, "dt_ms": 0}]
for i in range(1, steps + 1):
    points.append({"x": round(x1 + (x2 - x1) * i / steps, 1), "y": round(y1 + (y2 - y1) * i / steps, 1), "dt_ms": 32})
# 終点で16msごとに0.5pt揺らし、約250ms止める。
for i in range(16):
    points.append({"x": x2, "y": y2 + (0.5 if i % 2 == 0 else 0), "dt_ms": 16})
print(json.dumps(points, separators=(",", ":")))
' "$@"
}

# 端末の貸し借りの記録。worktreeどうしで共有するgitのディレクトリに置く。
# 並行するスレッドはworktreeを分けるので、借り手はworktreeのパスで表す。スレッドのリストを読まずに、シェルだけで判断できるようにするため。
lock_root() {
    local common
    common=$(git rev-parse --path-format=absolute --git-common-dir) || fail "gitのリポジトリの外で走らせている"
    mkdir -p "$common/sim-locks"
    echo "$common/sim-locks"
}

borrower() {
    git rev-parse --show-toplevel || fail "gitのworktreeの外で走らせている"
}

# 貸し借りする端末。番号の端末（Scia 1〜）を先に、機種の違う端末（Scia iPad 1〜、Scia Duo）を名前の順に並べる。
# 名前が「Scia 」で始まるほかの端末は貸し借りしない。Scia Scenarioはmake scenario-*が、
# テストを任せる別のMacの端末（Scia Remote 1など）はTools/remote-test-worker.shが、借りずに専用に使うため。
# 引数にnumberedを渡すと、番号の端末だけを出す。端末を省いたacquireが貸すのはこれだけで、残りは名指ししたときだけ貸す。
# 端末を省いて借りるmake testが、機種の違う端末で走らないようにするため。
pool() {
    xcrun simctl list devices -j | /usr/bin/python3 -I -c '
import json, re, sys
numbered_only = sys.argv[1:] == ["numbered"]
names = {d["name"] for ds in json.load(sys.stdin)["devices"].values() for d in ds if re.fullmatch(r"Scia ([0-9]+|iPad [0-9]+|Duo)", d["name"])}
def numbered(name):
    return re.fullmatch(r"Scia [0-9]+", name) is not None
def order(name):
    # 数字は数として比べる（Scia iPad 2をScia iPad 10より先に並べる）。
    return (not numbered(name), [int(part) if part.isdigit() else part for part in re.split(r"([0-9]+)", name)])
print("\n".join(sorted((n for n in names if numbered(n) or not numbered_only), key=order)))
' "$@"
}

# 借りたまま返さずに止まったスレッドのため、この秒数より古い貸し出しは返されたものとして扱う。
LEASE_SECONDS=${LEASE_SECONDS:-1800}

# 貸し出しの記録を読んで書き換える処理は、.guardをlockfで持って1つずつ走らせる。
# 2つのスレッドが同じ端末を空きと見て、両方が借りる入れ違いを起こさないため。
guarded() {
    lockf -k -t 30 "$(lock_root)/.guard" "$0" "$@"
}

# 端末を今借りているworktree。借りられていないか、期限が切れていれば空を出す。
lease_holder() {
    local file="$(lock_root)/$1.lease" holder since
    [ -f "$file" ] || return 0
    read -r since holder < "$file"
    [ $(( $(date +%s) - since )) -le "$LEASE_SECONDS" ] || return 0
    echo "$holder"
}

# 端末に最後に設定を戻してビルドを入れたworktreeと、入れ終えたか（claimed、ready）。
build_state() {
    local file="$(lock_root)/$1.build"
    [ -f "$file" ] && cat "$file"
    return 0
}

# 以下の__で始まる操作は、guardedから.guardを持った状態で呼ばれる。
command___acquire_try() {
    local me=$1 want=${2:-} root sim held='' candidates procs tests
    root=$(lock_root)
    # すでに借りていれば、同じ端末を延ばす。別の端末を指定されたら、借りていたものを返す。
    # 端末を省いたときは、番号の端末だけを見る。名指しで借りた端末（Scia iPad 1など）はそのまま持たせ、延ばす端末にもしない。
    # make testが、このworktreeが確かめのために借りている機種の違う端末で走らないようにするため。
    while IFS= read -r sim; do
        [ -n "$sim" ] && [ "$(lease_holder "$sim")" = "$me" ] || continue
        if [ -z "$want" ] || [ "$want" = "$sim" ]; then
            held=$sim
        else
            rm -f "$root/$sim.lease"
        fi
    done <<< "$(if [ -n "$want" ]; then pool; else pool numbered; fi)"
    if [ -n "$held" ]; then
        tests=$(running_tests "$held") || fail "${held}でテストが走っているかを調べられない"
        [ -z "$tests" ] || fail "${held}ではmake testが走っている。終わるまで触らない（Tools/sim.sh busy '${held}'で確かめる）
$tests"
        echo "$(date +%s) $me" > "$root/$held.lease"
        if [ "$(build_state "$held")" = "$me ready" ]; then echo "$held ready"; else echo "$held claimed"; fi
        return 0
    fi
    # 前に自分のビルドを入れ終えた端末を先に試す。入れ直しを省けるため。
    candidates=$( { if [ -n "$want" ]; then echo "$want"; else pool numbered; fi; } | while IFS= read -r sim; do
        if [ "$(build_state "$sim")" = "$me ready" ]; then echo "0 $sim"; else echo "1 $sim"; fi
    done | sort -s -k1,1 | cut -d' ' -f2-)
    while IFS= read -r sim; do
        [ -n "$sim" ] && [ -z "$(lease_holder "$sim")" ] || continue
        # 返したあとも走り続けるバックグラウンドの処理（make test、録画など）が残っていれば、借りられない。
        # 調べられなかったときに、出力が空なのを空きと取り違えないよう、失敗したら止める。
        procs=$(busy_procs "$sim" "$me") || fail "${sim}を使っている処理を調べられない"
        [ -z "$procs" ] || continue
        # 30分より長いテストで貸し出しが切れても、走っている間は、テストを起動したworktreeにも貸さない。
        tests=$(running_tests "$sim") || fail "${sim}でテストが走っているかを調べられない"
        [ -z "$tests" ] || continue
        echo "$(date +%s) $me" > "$root/$sim.lease"
        if [ "$(build_state "$sim")" = "$me ready" ]; then
            echo "$sim ready"
        else
            echo "$me claimed" > "$root/$sim.build"
            echo "$sim claimed"
        fi
        return 0
    done <<< "$candidates"
    return 75
}

command___release() {
    local me=$1 sim
    shift
    while IFS= read -r sim; do
        [ -n "$sim" ] && [ "$(lease_holder "$sim")" = "$me" ] && rm -f "$(lock_root)/$sim.lease"
    done <<< "$(pool "$@")"
    return 0
}

# 借りる途中で失敗した端末だけを返す。このworktreeがほかに借りている端末は持たせたままにする。
command___release_one() {
    local me=$1 sim=$2
    [ "$(lease_holder "$sim")" != "$me" ] || rm -f "$(lock_root)/$sim.lease"
}

command___ready() {
    local sim=$1 me=$2
    [ "$(lease_holder "$sim")" = "$me" ] || fail "${sim}を借りていない（借りているもの: $(lease_holder "$sim" | sed 's/^$/なし/')）"
    echo "$me ready" > "$(lock_root)/$sim.build"
}

# 端末を受け取るほかの操作の前に、このworktreeが借りているかを確かめる。借りずに触ると、ほかのスレッドの確かめを乱すため。
require_lease() {
    local sim=$1 holder tests
    holder=$(lease_holder "$sim")
    [ "$holder" = "$(borrower)" ] || fail "${sim}を借りていない（借りているもの: ${holder:-なし}）。先にTools/sim.sh acquireで借りる"
    tests=$(running_tests "$sim") || fail "${sim}でテストが走っているかを調べられない"
    [ -z "$tests" ] || fail "${sim}ではmake testが走っている。終わるまで触らない
$tests"
}

device_udid() {
    local udid
    udid=$(xcrun simctl list devices -j | /usr/bin/python3 -I -c '
import json, sys
for devices in json.load(sys.stdin)["devices"].values():
    for d in devices:
        if d["name"] == sys.argv[1] or d["udid"] == sys.argv[1]:
            print(d["udid"]); sys.exit()
' "$1")
    [ -n "$udid" ] || fail "端末が見つからない: $1"
    echo "$udid"
}

# 端末の使わないサービスを、simslimで写真のほかすべて止めた状態にする。メモリを減らすため。
# simslimの設定は、作り直した端末やxcrun simctl cloneで作った端末には引き継がれず、外れていても端末は動くので気づけない。
# 外れているか、前の借り手が確かめのために分類を残していれば、入れ直す。入れ直すと端末が再起動する。
ensure_slim() {
    local sim=$1 udid
    command -v simslim > /dev/null || fail "simslimがない。brew install mobai-app/tap/simslimで入れる"
    udid=$(device_udid "$sim")
    simslim verify "$udid" --except photos > /dev/null 2>&1 && return 0
    echo "sim.sh: ${sim}の使わないサービスを止め直す（端末が再起動する）" >&2
    simslim on "$udid" --except photos >&2 || fail "${sim}の使わないサービスを止められない"
}

# 端末のクリップボードを、Macのクリップボードから切り離して空にする。
# DeviceHub（Xcode 27でSimulator.appに代わったアプリ）は、端末の画面を開いている間、Macのクリップボードを端末へ書き込む。
# Macのクリップボードには、Universal Clipboardで届いたiPhoneのコピーも入るため、agentが投稿欄でペーストすると、ユーザーが仕事でコピーしたものが投稿される。
# 同期は端末ごとの設定（DeviceHubの「Use Shared Clipboard」）なので、クローンで作り直した端末でも切れるよう、借りるたびに書く。
isolate_pasteboard() {
    local sim=$1 udid
    udid=$(device_udid "$sim")
    # -dict-addは端末ごとの辞書を丸ごと置き換える。いまDeviceHubがこの辞書に持つのはこの項目だけなので、ほかの端末ごとの設定は消えない。
    # DeviceHubがここにほかの項目を持つようになると、借りるたびにそれが既定に戻る。そうなったら、辞書を読んで足す形にする。
    defaults write "$HOME/Library/Containers/com.apple.dt.Devices/Data/Library/Preferences/com.apple.dt.Devices" \
        DevicePreferences -dict-add "$udid" '<dict><key>pasteboardSyncEnabled</key><false/></dict>' \
        || fail "${sim}のクリップボードの同期を切れない"
    # 切る前に同期で入ったものを残さない。
    clear_pasteboard "$udid" || fail "${sim}のクリップボードを空にできない"
}

# simctl pbcopyは、端末の中のクリップボードのサービス（pasted）の応答を約1秒だけ待つ。
# pastedは使われないと止まり、止まっていると、起動が間に合わずに時間切れ（NSPOSIXErrorDomainの60）で終わる。
# 呼び出しがpastedを起動するので、時間切れのときだけ、通るまでやり直す。起動した直後の端末では、12秒後のやり直しも時間切れになったことがある。
# ほかの失敗と、上限まで時間切れが続いたときは、空にできていないので失敗で返す。
PASTEBOARD_TIMEOUT=${PASTEBOARD_TIMEOUT:-30}
clear_pasteboard() {
    local udid=$1 started errors
    started=$(date +%s)
    while true; do
        if errors=$(printf '' | xcrun simctl pbcopy "$udid" 2>&1); then return 0; fi
        case $errors in
            *'code=60'*) ;;
            *) echo "$errors" >&2; return 1 ;;
        esac
        if [ $(( $(date +%s) - started )) -ge "$PASTEBOARD_TIMEOUT" ]; then
            echo "$errors" >&2
            return 1
        fi
        sleep 1
    done
}

# このworktreeが今借りている端末。
leased_sims() {
    local me=$1 sim sims
    sims=$(pool) || fail "端末のリストを読めない"
    while IFS= read -r sim; do
        if [ -n "$sim" ] && [ "$(lease_holder "$sim")" = "$me" ]; then echo "$sim"; fi
    done <<< "$sims"
}

command_acquire() {
    local wait=540 want='' me out status deadline held_before
    while [ $# -gt 0 ]; do
        case $1 in
            --wait) wait=$2; shift 2 ;;
            *) want=$1; shift ;;
        esac
    done
    [ -z "$want" ] || pool | grep -qxF "$want" || fail "貸す端末にない: $want"
    me=$(borrower)
    # 借りたまま延ばすときは、サービスを止め直さない。止め直すと端末が再起動し、借り手が走らせている処理が止まるため。
    # リストを読めないまま進むと、延ばす端末を新しく貸す端末と取り違えて止め直すので、止める。
    held_before=$(leased_sims "$me") || exit 1
    # 回数ではなく経過時間で数える。.guardの取り合いでlockfが待つ時間も、上限に含めるため。0なら上限なく待つ。
    deadline=$(( $(date +%s) + wait ))
    while true; do
        status=0
        out=$(guarded __acquire_try "$me" "$want") || status=$?
        if [ "$status" -eq 0 ]; then
            # 電源の切れた端末を貸すと、借りた側の設定を戻す手順やテストが失敗するので、起動してから貸す。
            # 起動を待つ間はほかのスレッドが借りられるよう、.guardの外で行う。起動済みならすぐ戻る。
            # 起動できなければ、使えない端末を30分ふさがないよう返してから失敗する。
            if ! xcrun simctl bootstatus "${out% *}" -b > /dev/null; then
                guarded __release_one "$me" "${out% *}"
                fail "${out% *}を起動できない"
            fi
            if ! grep -qxF "${out% *}" <<< "$held_before" && ! (ensure_slim "${out% *}"); then
                guarded __release_one "$me" "${out% *}"
                fail "${out% *}を貸せない"
            fi
            # 切れなければ、ユーザーのコピーが入りうる端末を貸さず、30分ふさがないよう返してから失敗する。
            if ! (isolate_pasteboard "${out% *}"); then
                guarded __release_one "$me" "${out% *}"
                fail "${out% *}のクリップボードをMacから切り離せない"
            fi
            echo "$out"
            return
        fi
        [ "$status" -eq 75 ] || fail "借りられない（終了コード ${status}）"
        if [ "$wait" -ne 0 ] && [ "$(date +%s)" -ge "$deadline" ]; then
            echo "sim.sh: 空いている端末がない。もう一度acquireして待つ" >&2
            command_status >&2
            exit 75
        fi
        sleep 2
    done
}

command_release() {
    case ${1:-} in
        '') guarded __release "$(borrower)" ;;
        --numbered) guarded __release "$(borrower)" numbered ;;
        *) fail "使い方: Tools/sim.sh release [--numbered]" ;;
    esac
    echo "返した: $(borrower)"
}

command_ready() {
    [ $# -eq 1 ] || fail "使い方: Tools/sim.sh ready '<端末>'"
    guarded __ready "$1" "$(borrower)"
    echo "入れ終えた: $1"
}

command_leased() {
    local sim=${1:-} me candidate sims
    # 端末のリストを読めないときに、貸し借りする端末を貸し借りしない端末と取り違えて素通りさせないよう、止める。
    if [ "$sim" = --numbered ]; then
        sim=''
        sims=$(pool numbered) || fail "端末のリストを読めない"
    else
        sims=$(pool) || fail "端末のリストを読めない"
    fi
    if [ -z "$sim" ]; then
        me=$(borrower)
        while IFS= read -r candidate; do
            if [ -n "$candidate" ] && [ "$(lease_holder "$candidate")" = "$me" ]; then
                sim=$candidate
                break
            fi
        done <<< "$sims"
        [ -n "$sim" ] || fail "端末を借りていない。先にTools/sim.sh acquireで借りる"
        require_lease "$sim"
    elif grep -qxF "$sim" <<< "$sims"; then
        require_lease "$sim"
    fi
    echo "$sim"
}

command_ctl() {
    [ $# -ge 2 ] || fail "使い方: Tools/sim.sh ctl '<端末>' <simctlの操作> [引数...]"
    local sim=$1 operation=$2 sims
    shift 2
    # UDIDは名前と照らし合わせないと貸し借りする端末かが分からないので、名前だけを受け付ける。
    # 端末のリストを読めないときに、貸し借りする端末を貸し借りしない端末と取り違えて素通りさせないよう、止める。
    sims=$(pool) || fail "端末のリストを読めない"
    # 端末をいくつも受け取る操作（erase、delete）や、オプションの値として端末を渡す書き方でも、引数に出てくる貸し借りの端末は全部確かめる。
    local argument
    for argument in "$sim" "$@"; do
        case $argument in
            booted|all) fail "${argument}は、ほかのスレッドが使っている端末にも届く。借りた端末の名前を書く" ;;
        esac
        [[ ! $argument =~ ^[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}$ ]] || fail "端末は、UDIDではなく名前で書く"
        if grep -qxF -- "$argument" <<< "$sims"; then
            require_lease "$argument"
        fi
    done
    exec xcrun simctl "$operation" "$sim" "$@"
}

command_axe() {
    [ $# -ge 2 ] || fail "使い方: Tools/sim.sh axe '<端末>' <操作> [引数...]"
    local sim=$1 operation=$2 argument udid sims
    shift 2
    sims=$(pool) || fail "端末のリストを読めない"
    grep -qxF -- "$sim" <<< "$sims" || fail "貸す端末の名前で書く: $sim"
    require_lease "$sim"
    # batchなどは別の入力から端末を指定できるため、1台への入力と読み取りだけを許す。
    case $operation in
        tap|swipe|drag|draw|touch|type|key|key-sequence|key-combo|button|gesture|slider|hinge|rotate|describe-ui|displays) ;;
        *) fail "対応していないAXeの操作: $operation" ;;
    esac
    for argument in "$@"; do
        case $argument in
            --) break ;;
            --udid|--udid=*) fail "--udidは渡さない。借りた端末の名前から決める" ;;
        esac
    done
    udid=$(device_udid "$sim")
    exec axe "$operation" --udid "$udid" "$@"
}

command_status() {
    local sim holder build procs
    while IFS= read -r sim; do
        [ -n "$sim" ] || continue
        holder=$(lease_holder "$sim")
        build=$(build_state "$sim")
        procs=$(busy_procs "$sim" "" | grep -c . || true)
        echo "$sim: 借り手=${holder:-なし} ビルド=${build:-なし} 使っている処理=${procs}件"
    done <<< "$(pool)"
}

[ $# -ge 1 ] || fail "使い方: Tools/sim.sh shot|dump|reset|busy|ready '<端末>' [オプション]、Tools/sim.sh open '<端末>' <URL>、Tools/sim.sh ctl '<端末>' <simctlの操作> [引数...]、Tools/sim.sh axe '<端末>' <操作> [引数...]、Tools/sim.sh acquire [--wait <秒>] ['<端末>']、Tools/sim.sh release [--numbered]、Tools/sim.sh status、Tools/sim.sh leased ['<端末>']、Tools/sim.sh drag <x1> <y1> <x2> <y2>"
subcommand=$1
shift
case $subcommand in
    shot) command_shot "$@" ;;
    dump) command_dump "$@" ;;
    open) command_open "$@" ;;
    drag) command_drag "$@" ;;
    reset) command_reset "$@" ;;
    busy) command_busy "$@" ;;
    acquire) command_acquire "$@" ;;
    release) command_release "$@" ;;
    ready) command_ready "$@" ;;
    status) command_status "$@" ;;
    leased) command_leased "$@" ;;
    ctl) command_ctl "$@" ;;
    axe) command_axe "$@" ;;
    __acquire_try) command___acquire_try "$@" ;;
    __release) command___release "$@" ;;
    __release_one) command___release_one "$@" ;;
    __ready) command___ready "$@" ;;
    *) fail "知らない操作: $subcommand" ;;
esac
