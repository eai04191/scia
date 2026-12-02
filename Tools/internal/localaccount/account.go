package localaccount

import (
	"bytes"
	"crypto/tls"
	"crypto/x509"
	"encoding/json"
	"fmt"
	"io"
	"mime/multipart"
	"net/http"
	"net/url"
	"os"
	"os/exec"
	"strings"

	"scia.tools/internal/tool"
)

const usage = "使い方: Tools/run add-local-account '<端末>' <サーバーのURL> <ユーザー名> (--container <webのコンテナ> | --password <パスワード>) [--cacert <CAのpem>]"
const scopes = "read write"
const tokenScript = `
app = Doorkeeper::Application.find_by!(uid: ENV.fetch("SCIA_CLIENT_ID"))
user = Account.find_local!(ENV.fetch("SCIA_USERNAME")).user
token = Doorkeeper::AccessToken.create!(application: app, resource_owner_id: user.id, scopes: app.scopes.to_s)
puts "SCIA_TOKEN=#{token.token}"
`

type options struct{ device, instance, username, container, password, cacert string }

func parse(args []string) (options, error) {
	if len(args) < 3 {
		return options{}, fmt.Errorf("%s", usage)
	}
	o := options{device: args[0], instance: strings.TrimSuffix(args[1], "/"), username: args[2]}
	for i := 3; i < len(args); i += 2 {
		var dest *string
		switch args[i] {
		case "--container":
			dest = &o.container
		case "--password":
			dest = &o.password
		case "--cacert":
			dest = &o.cacert
		default:
			return o, fmt.Errorf("知らない引数: %s", args[i])
		}
		if i+1 >= len(args) || args[i+1] == "" {
			return o, fmt.Errorf("%sの値がない", args[i])
		}
		*dest = args[i+1]
	}
	if o.container == "" && o.password == "" {
		return o, fmt.Errorf("--containerか--passwordのどちらかを渡す")
	}
	if o.container != "" && o.password != "" {
		return o, fmt.Errorf("--containerと--passwordは同時に渡さない")
	}
	return o, nil
}

func Run(args []string) error {
	if err := run(args); err != nil {
		return fmt.Errorf("add-local-account: %w", err)
	}
	return nil
}

func run(args []string) error {
	o, err := parse(args)
	if err != nil {
		return err
	}
	transport := http.DefaultTransport.(*http.Transport).Clone()
	defer transport.CloseIdleConnections()
	if o.cacert != "" {
		pem, err := os.ReadFile(o.cacert)
		if err != nil {
			return err
		}
		roots := x509.NewCertPool()
		if !roots.AppendCertsFromPEM(pem) {
			return fmt.Errorf("CAの証明書を読めない: %s", o.cacert)
		}
		transport.TLSClientConfig = &tls.Config{RootCAs: roots}
	}
	client := &http.Client{Transport: transport, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	app, err := post(client, o.instance+"/api/v1/apps", map[string]string{
		"client_name": "Scia", "redirect_uris": "urn:ietf:wg:oauth:2.0:oob", "scopes": scopes,
	})
	if err != nil {
		return fmt.Errorf("アプリを登録できなかった: %w", err)
	}
	clientID, err := field(app, "client_id")
	if err != nil {
		return err
	}
	clientSecret, err := field(app, "client_secret")
	if err != nil {
		return err
	}
	token, err := accessToken(client, o, clientID, clientSecret)
	if err != nil {
		return err
	}
	query := url.Values{"instance": {o.instance}, "token": {token}, "client_id": {clientID}, "client_secret": {clientSecret}}
	if err := tool.Run(tool.Path("Tools", "run"), "sim", "open", o.device, "scia-debug://add-account?"+query.Encode()); err != nil {
		return err
	}
	fmt.Printf("add-local-account: %s を %s に送った\n", o.username, o.device)
	return nil
}

func post(client *http.Client, endpoint string, fields map[string]string) ([]byte, error) {
	var body bytes.Buffer
	form := multipart.NewWriter(&body)
	for name, value := range fields {
		if err := form.WriteField(name, value); err != nil {
			return nil, err
		}
	}
	if err := form.Close(); err != nil {
		return nil, err
	}
	response, err := client.Post(endpoint, form.FormDataContentType(), &body)
	if err != nil {
		return nil, err
	}
	defer response.Body.Close()
	data, err := io.ReadAll(response.Body)
	if err != nil {
		return nil, err
	}
	if response.StatusCode >= 400 {
		return nil, fmt.Errorf("HTTP %d: %s", response.StatusCode, data)
	}
	return data, nil
}

func field(data []byte, key string) (string, error) {
	var fields map[string]json.RawMessage
	if err := json.Unmarshal(data, &fields); err != nil {
		return "", err
	}
	var value string
	if err := json.Unmarshal(fields[key], &value); err != nil {
		return "", fmt.Errorf("%sが文字列ではない", key)
	}
	if value == "" {
		return "", fmt.Errorf("%sが空", key)
	}
	return value, nil
}

func accessToken(client *http.Client, o options, clientID, clientSecret string) (string, error) {
	if o.container != "" {
		output, err := exec.Command("docker", "exec", "-e", "SCIA_CLIENT_ID="+clientID, "-e", "SCIA_USERNAME="+o.username, o.container, "bin/rails", "runner", tokenScript).CombinedOutput()
		if err != nil {
			return "", fmt.Errorf("トークンを作れなかった: %s: %v", output, err)
		}
		var tokens []string
		for _, line := range strings.Split(string(output), "\n") {
			if strings.HasPrefix(line, "SCIA_TOKEN=") {
				tokens = append(tokens, strings.TrimPrefix(line, "SCIA_TOKEN="))
			}
		}
		token := strings.Join(tokens, "\n")
		if token == "" {
			return "", fmt.Errorf("rails runnerの出力にトークンがない: %s", output)
		}
		return token, nil
	}
	response, err := post(client, o.instance+"/oauth/token", map[string]string{
		"grant_type": "password", "username": o.username, "password": o.password,
		"client_id": clientID, "client_secret": clientSecret, "scope": scopes,
	})
	if err != nil {
		return "", fmt.Errorf("トークンを取れなかった: %w", err)
	}
	return field(response, "access_token")
}
