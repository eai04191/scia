PROJECT := Scia.xcodeproj
SCHEME := Scia
DERIVED_DATA := DerivedData
SIM_DESTINATION ?= generic/platform=iOS Simulator
# 端末を指定しないビルドは、既定ではシミュレーターの全アーキテクチャ（arm64とx86_64）をビルドする。このMacで動く分だけにして、コンパイルを半分にする
SIM_ARCH ?= $(shell uname -m)
# コンパイルキャッシュを使うか（YESかNO）。キャッシュから戻したファイルのインデックスは書き直されず、前の中身のまま残る。インデックスを読むindex-lintを走らせる呼び出しでは、いっしょに走らせるテストのビルドも含めて使わない。途中で切り替えると、全部コンパイルし直しになる
COMPILATION_CACHE ?= YES
ifneq ($(filter index-lint check-here check-steps check-test-here,$(MAKECMDGOALS)),)
export COMPILATION_CACHE := NO
endif
# 同じDerivedDataを使うDebugのビルドには、すべてコンパイルキャッシュの設定を渡す（Config/Cache.xcconfig）。Tools/run system-ui-checkにも渡す
# パッケージのターゲットはworktreeのScia.xcodeprojをカレントにしてコンパイルし、Cache.xcconfigのprefix mappingはその場所を置き換えないので、worktreeのルートも置き換える。置き換えないと、ほかのworktreeが溜めたパッケージのビルドキャッシュにヒットしない。xcconfigにはパッケージのターゲットからworktreeのルートを指す設定がないので、ここで渡す
# 値はXcodeがStringListとして空白で分けるので、二重引用符で囲み、シェルが分けないよう一重引用符で囲む
CACHE_XCCONFIG := -xcconfig Config/Cache.xcconfig SCIA_COMPILATION_CACHE=$(COMPILATION_CACHE) 'SWIFT_OTHER_PREFIX_MAPPINGS="$(CURDIR)=/^wt"' 'CLANG_OTHER_PREFIX_MAPPINGS="$(CURDIR)=/^wt"'

.PHONY: generate app-info check-app-info strings check-strings proto check-proto setting-keys check-settings-compat test-settings-compat lint test-lint test-sim-guard test-report-image-guard test-what-to-test test-coined-words test-pause-comma test-agent-workflow test-core test-core-here test-memory-cache test-release build-release-strict build warnings test test-here test-on-sim sim-keyboard scenario-build scenario-setup scenario-reset scenario-run archive testflight testflight-external promo readme-screenshots readme-icons update-known-servers check check-here check-steps check-test check-test-here hooks scheduled-push scheduled-push-uninstall menu-editor clean

## project.ymlからXcodeプロジェクトを生成する
generate:
	xcodegen generate

## Config/app-info.jsonから、App/Sources/Settings/AppInfo.generated.swift、Packages/SciaCore/Sources/SciaCore/AppName.generated.swift、README.mdの生成のセクションを書き出す
## アプリの名前、謝辞、第三者のライセンス、Scia自身のリンクは、JSONだけを編集する。書き出したものは直接編集せず、JSONと一緒にcommitする。合っているかはmake checkが調べる
## JSONのcontactは、クラッシュした投稿の報告の宛先（メールとMastodonのハンドル）
app-info:
	Tools/run generate-app-info

## 書き出したものがConfig/app-info.jsonと合っているかを調べる
check-app-info:
	Tools/run generate-app-info --check

## ビルドが書き出した文言とInfo.plistから、String Catalog（SciaCoreとAppのLocalizable.xcstrings、AppのInfoPlist.xcstrings）を書き出す。文言を足したり変えたりしたら走らせてcommitする
strings: build
	Tools/run sync-strings $(DERIVED_DATA) $(SIM_ARCH)

## String Catalogがソースの文言と合っているかを調べる。ビルドしてから走らせる。make checkとmake check-testは、アプリのビルドのあとに走らせる
check-strings:
	Tools/run sync-strings --check $(DERIVED_DATA) $(SIM_ARCH)

## 設定の保存の形（Packages/SciaCore/Proto）からSwiftのコードを生成する。.protoを変えたら走らせ、生成したコードと一緒にcommitする（docs/settings-storage.md）
## 生成用のプラグインは、SciaCoreが固定したバージョンのswift-protobufからビルドする
PROTO_DIR := Packages/SciaCore/Proto
PROTO_OUT := Packages/SciaCore/Sources/SciaCore/Settings/Generated
proto:
	@Tools/run proto generate $(PROTO_DIR) $(PROTO_OUT)

## .protoの書き方と、生成したコードが.protoと合っているかを調べる
check-proto:
	@Tools/run proto check $(PROTO_DIR) $(PROTO_OUT)

## プリセットの設定のキーの登録（SettingKeyRegistry）から、キーと種類と選べる値の一覧（Packages/SciaCore/Tests/SciaCoreTests/Fixtures/setting-keys.json）を書き出す。登録を変えたら走らせてcommitする
setting-keys:
	cd Packages/SciaCore && SCIA_WRITE_SETTING_KEYS=1 swift test --quiet --filter SettingKeyListTests

## 設定の保存形式をローカルのmainと比べ、互換性を壊す変更を落とす。make check、make check-testのエントリーポイント（Tools/run test-dispatch）がローカルで実行する
check-settings-compat:
	@Tools/run compare-settings-main

## mainと比べる検査（Tools/run check-settings-compat）の、壊す変更を見つけ、足すだけの変更を通すことのテスト
test-settings-compat:
	Tools/run check-settings-compat --self-test

## .swiftlint.ymlとTools/SciaLintの規則に反する書き方を検出する。swiftlintはbrew install swiftlintで入れる
## 設定を明示しないと、worktreeでは親のディレクトリにある元のcheckoutの.swiftlint.ymlも重ねて読み、そちらにない規則が外れる
## 呼び出しや文字列の補間の形で決まる規則は、構文木で調べるTools/SciaLintで検出する。規則はTools/SciaLint/Sources/SciaLintRules/Rule.swiftのLinter.rulesにある。Releaseでビルドしたものを使い回す（Tools/run scia-lint-tool）
## 書き直した造語は、Tools/run check-coined-wordsで検出する。語と、同じ綴りで別の意味の語は、Tools/coined-words.jsonにある
## Markdownの文の先頭にある短い主題のすぐあとの読点（「成功は、」）は、Tools/run check-pause-commaで検出する
lint:
	swiftlint lint --quiet --config .swiftlint.yml
	Tools/run scia-lint-tool run scia-lint .
	Tools/run check-device-cutouts
	Tools/run check-coined-words
	Tools/run check-pause-comma
	Tools/run check-symbol-data
	@# macOSのbashは、UTF-8のロケールで変数名の直後の非ASCII文字を変数名の続きと読むので、${name}の形で区切る
	@git ls-files -z -- '*.sh' Makefile Tools/git-hooks | xargs -0 perl -Mutf8 -CSD -ne 'next if /^\s*@?#/; if (/(?<![\\\$$])\$$\$$?[A-Za-z_][A-Za-z0-9_]*[^\x00-\x7F]/) { print "$$ARGV:$$.: error: 変数名を波括弧で区切る: $$_"; $$bad = 1 } close ARGV if eof; END { exit($$bad // 0) }'

## Tools/SciaLintのルールのテストを実行する。Tools/SciaLintの中身とSwiftのバージョンが前回通ったときと同じならスキップする（Tools/run scia-lint-tool）
test-lint:
	Tools/run scia-lint-tool test

## 借りていない端末への命令を止めるhook（Tools/run sim-lease-guard）の、コマンドから端末を読み取る部分のテスト
test-sim-guard:
	Tools/run sim-lease-guard --self-test

## 画像を送らずに終えるターンを止めるhook（Tools/run report-image-guard）の、ターンの読み方と止める条件のテスト
test-report-image-guard:
	Tools/run report-image-guard --self-test

## TestFlightのWhat to Testを書き出す部分（Tools/run what-to-test）の、生成に渡す差分と本文の文字数の収め方のテスト
test-what-to-test:
	Tools/run what-to-test --self-test

## 造語の検査（Tools/run check-coined-words）と表示の置き換え（.claude/skills/display-word-filter）の、書き直した言い方を見つけ、同じ綴りで別の意味の語を見逃すことのテスト
test-coined-words:
	Tools/run check-coined-words --self-test
	node --test Tools/tests/display-word-filter.test.mjs

## 読点の検査（Tools/run check-pause-comma）の、間を作るだけの読点を見つけ、残す読点を見逃すことのテスト
test-pause-comma:
	Tools/run check-pause-comma --self-test

## ClaudeとCodexのsim操作のガード、端末の貸し借り、マージキューを一時リポジトリで検証する
test-agent-workflow:
	go -C Tools test ./internal/sim ./internal/guards ./internal/mergequeue ./internal/checkstamp ./internal/checklogged ./internal/steptime ./internal/testdispatch ./internal/remoteworker

.PHONY: test-tools
## Goのツールを型検査・テストし、整形と静的検査を通す
test-tools:
	@test -z "$$(gofmt -l Tools/cmd Tools/internal)" || { gofmt -l Tools/cmd Tools/internal; exit 1; }
	go -C Tools test ./...
	@# 表に書いていない、コンパイルするターゲットを見つけるテスト。読むMakefileがToolsの外にあるので、Makefileだけを変えると、前の結果が使い回される
	go -C Tools test -count=1 ./internal/buildcommand
	go -C Tools vet ./...
	node --test Tools/tests/display-word-filter.test.mjs

# SciaCoreのテストを走らせる手順。$(1)はswift testに足す引数
TEST_LOGS := $(abspath $(DERIVED_DATA)/test-logs)
define run-core-tests
@mkdir -p "$(TEST_LOGS)"
@attachments=$$(mktemp -d "$(TEST_LOGS)/failed-attachments-XXXXXX") || exit $$?; \
	(cd Packages/SciaCore && swift test --attachments-path "$$attachments" $(1)); status=$$?; \
	rmdir "$$attachments" 2>/dev/null || true; exit $$status
endef

## SciaCoreのユニットテストをmacOS上で実行する（シミュレーター不要）
## 走らせたMacでコンパイルする。別のMacで走らせるのはTools/run test-dispatch remote test-core（docs/test-dispatch.md）
test-core:
	$(run-core-tests)

## 別のMacで、Tools/run test-dispatch remote test-coreの依頼を受けた側が走らせる。CORE_TEST_ARGSはswift testに足す引数
## make checkが走らせるtest-coreではCORE_TEST_ARGSを読まない。読むと、一部しか走らせていない回をcheckが通ったものとして記録できてしまう
test-core-here:
	$(call run-core-tests,$(CORE_TEST_ARGS))

## Sciaに依存しないキャッシュのパッケージ（Packages/MemoryCache）のテストをmacOS上で実行する
test-memory-cache:
	swift test --package-path Packages/MemoryCache --quiet

## SciaCoreとMemoryCacheのテストを、Release構成で実行する。最適化したビルドでだけ変わる挙動を見つける。make checkには入っていない
## `@testable import`のために、テストできる形（-enable-testing）でビルドする
## WARNINGS=errorを渡すと、警告をエラーとして扱う。Package.swiftが警告をエラーにするのはDebug構成だけなので、Releaseにしかない警告はこれで見つける
RELEASE_WARNING_FLAGS := $(if $(filter error,$(WARNINGS)),-Xswiftc -warnings-as-errors)
test-release:
	$(call run-core-tests,-c release -Xswiftc -enable-testing $(RELEASE_WARNING_FLAGS))
	swift test --package-path Packages/MemoryCache -c release -Xswiftc -enable-testing $(RELEASE_WARNING_FLAGS) --quiet

## アプリをシミュレーター向けに、Releaseで、警告をエラーとして扱ってビルドする。project.ymlはReleaseで警告を止めないので、Releaseにしかない警告はこれで見つける
## 警告をエラーとして扱っても止まらない警告（Tools/run check-warningsの冒頭）は、ビルドのあとに診断ファイルを読んで見つける
# SwiftPMのPackage.swiftには環境変数、アプリと共有拡張にはビルド設定で渡す。標準の警告設定を引数で上書きすると、外部パッケージの警告抑制と衝突する
# Xcodeは環境変数だけを変えてもパッケージの設定を再評価しないため、通常のビルドとはキャッシュを分ける
RELEASE_STRICT_DERIVED_DATA := $(DERIVED_DATA)/release-strict
build-release-strict: export SCIA_STRICT_WARNINGS = YES
build-release-strict: generate
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -configuration Release -destination '$(SIM_DESTINATION)' -derivedDataPath $(RELEASE_STRICT_DERIVED_DATA) ARCHS=$(SIM_ARCH) SCIA_STRICT_WARNINGS=YES build
	Tools/run check-warnings $(RELEASE_STRICT_DERIVED_DATA) $(SIM_ARCH) Release

## アプリをシミュレーター向けにビルドする
build: generate
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -destination '$(SIM_DESTINATION)' -derivedDataPath $(DERIVED_DATA) $(CACHE_XCCONFIG) ARCHS=$(SIM_ARCH) build

## make buildのあとに残ったアプリのSwiftの警告を、差分ビルドで作り直さなかったファイルの分も含めて検出する
warnings: build
	Tools/run check-warnings $(DERIVED_DATA) $(SIM_ARCH)

## シミュレーター上でschemeのテストを実行する
## 貸し借りする端末（Scia 1〜、Scia iPad 1〜、Scia Duo）をSIMで指定するときは、このworktreeが借りている端末だけを受け付ける（Tools/run sim leased）
## 端末のiOSバージョンで初めて実行したときは、UIKitの公開されていない作りに頼る部分のUIテスト（SciaSystemUITests）も実行する（Tools/run system-ui-check）
## 通ったら、確かめた作業ツリーの中身を記録する
## ONLYにテストの識別子（空白区切りで複数）を渡すと、それだけを実行する。ローカルで実行し、SIMを省略するとこのworktreeが借りている端末（Tools/run sim acquire）を使うので、先に借りる。agentのシェルでは別のMacの端末で実行し、借りなくてよい（docs/test-dispatch.md）。全部は実行していないので、SciaSystemUITestsも実行せず、通っても中身を記録しない
## 失敗時の診断の収集は止める。集めると、simctl diagnoseが応答を待って600秒のタイムアウトまで止まるため
## 例: make test
## 例: make test ONLY='SciaTests/LinkLabelTests SciaTests/TimelineNoticeTests/progressGainingDigitWidensWithAnimation()'
## 例: make test SIM='iPhone 16 Pro'
TEST_TREE := $(DERIVED_DATA)/test-tree
# 行き先は端末の名前ではなく識別子で渡す（Tools/run sim destination）。名前だけではXcodeが対応する最新のiOSより古い端末が見つからない
TEST_ARGS = -project $(PROJECT) -scheme $(SCHEME) -destination '$(TEST_DESTINATION)' -derivedDataPath $(DERIVED_DATA) $(CACHE_XCCONFIG) -collect-test-diagnostics never
## 決めた端末をSIMに入れて呼び直す。テストの間ずっと、プロセスの引数に端末の名前が残り、Tools/run sim busyが使用中のプロセスとして見つけられるようにするため
## SIMもONLYもなければ別のMacで実行し、届かないときだけローカルの空いている枠で実行するので、端末は借りなくてよい（docs/test-dispatch.md）。ローカルではtest-here
test:
	@Tools/run test-dispatch dispatch test '$(SIM)' '$(ONLY)'

## ローカルの端末で実行する
test-here: generate
	@sim=$$(Tools/run sim leased '$(SIM)') && destination=$$(Tools/run sim destination "$$sim") && $(MAKE) --no-print-directory test-on-sim SIM="$$sim" TEST_DESTINATION="$$destination"

## make testから、走らせる端末を決めたあとに呼ぶ。直接は走らせない
test-on-sim:
	@mkdir -p $(DERIVED_DATA) && Tools/run check-stamp tree > $(TEST_TREE)
	@# アクセシビリティの要素を作る設定（Tools/run sim dumpが入れる）を切る。アプリは起動時にこの設定を読むので、端末の前の状態でテストの結果が変わらないよう、テストのアプリを起動する前に揃える
	xcrun simctl spawn '$(SIM)' defaults write com.apple.Accessibility ApplicationAccessibilityEnabled -bool false
	@# キーボードの描画のログ（UIKBRenderingLog）だけを切る。全体を走らせると10万行ほど出て、テストの出力を埋めるため。
	@# アプリのログは切らない。落ちた回のxcresultに標準出力として残り、テストの失敗の前後に何が起きたかを読めるようにするため
	xcrun simctl spawn '$(SIM)' log config --subsystem com.apple.UIKit --category UIKBRenderingLog --mode level:off
ifneq ($(strip $(ONLY)),)
	xcodebuild $(TEST_ARGS) test $(foreach t,$(ONLY),'-only-testing:$(t)')
else
	Tools/run step-time run build-for-testing xcodebuild $(TEST_ARGS) build-for-testing
	@# SciaCoreTestsとTextKit2LabelTestsはアプリの中で走らないので、まとめてSciaTestsと同じ端末で同時に走らせる。SciaTestsがアプリを入れて起動する15秒ほどの間に、ほぼ走り終える。
	@# 中断されたら、どちらのxcodebuildも停止して終了を待つ。フォアグラウンドで実行すると、シェルはそれが終わるまでシグナルを処理しないので、どちらもバックグラウンドで実行して待つ
	@# Tools/run watch-testsが、負荷と、なかなか終わらないSciaCoreのテストのスタックをtest-logs/watch-<時刻>に残す。Xcodeの結果のファイルは古いものから消えるので、落ちた回の分は、負荷の記録と一緒にtest-logs/failed-<時刻>にコピーする。取っている途中のスタックが欠けないよう、止めたあとに終わりを待ってからコピーする。別のMacで実行した回は、このフォルダーだけがローカルに届く
	@# 結果のファイルの名前は始めた秒で決まり、同時に始めると重なるので、SciaCoreTestsの分は名前を決めて書く。出力は混ざらないよう、ファイルに書いて落ちたときだけ出す
	@# SciaCoreTestsの分は、SciaTestsを待ってから待つので、終わった時刻を出力のファイルの更新日時から取って記録する
	@stamp=$$(date +%Y.%m.%d_%H-%M-%S); mkdir -p $(DERIVED_DATA)/test-logs; core_log=$(DERIVED_DATA)/test-logs/SciaCore-$$stamp.log; started=$$(date +%s); \
	stop() { kill $$core $$app $$watch 2>/dev/null; wait; echo "SciaCoreTestsとTextKit2LabelTestsの出力は$$core_log"; exit $$1; }; \
	trap 'stop 129' HUP; trap 'stop 130' INT; trap 'stop 143' TERM; \
	xcodebuild $(TEST_ARGS) -resultBundlePath "$(DERIVED_DATA)/Logs/Test/SciaCore-$$stamp.xcresult" -only-testing:SciaCoreTests -only-testing:TextKit2LabelTests test-without-building > "$$core_log" 2>&1 & core=$$!; \
	Tools/run watch-tests "$$core_log" "$(DERIVED_DATA)/test-logs/watch-$$stamp" '$(SIM)' & watch=$$!; \
	xcodebuild $(TEST_ARGS) -resultBundlePath "$(DERIVED_DATA)/Logs/Test/Scia-$$stamp.xcresult" -only-testing:SciaTests test-without-building & app=$$!; \
	wait $$app; app=$$?; Tools/run step-time record app-tests $$started $$app; wait $$core; core_status=$$?; Tools/run step-time record core-tests-on-sim $$started $$core_status $$(stat -f %m "$$core_log"); \
	kill $$watch 2>/dev/null; wait $$watch 2>/dev/null; \
	if [ $$app -ne 0 ] || [ $$core_status -ne 0 ]; then failed=$(DERIVED_DATA)/test-logs/failed-$$stamp; mkdir -p "$$failed"; cp -R "$(DERIVED_DATA)/Logs/Test/SciaCore-$$stamp.xcresult" "$(DERIVED_DATA)/Logs/Test/Scia-$$stamp.xcresult" "$(DERIVED_DATA)/test-logs/watch-$$stamp" "$$failed/" 2>/dev/null; echo "失敗した回のxcresultと実行中の負荷の記録は$${failed}に残しました"; fi; \
	if [ $$core_status -ne 0 ]; then grep -aE '✘|error:' "$$core_log" | tail -40; echo "SciaCoreTestsかTextKit2LabelTestsが落ちました。出力は$$core_log"; else grep -a 'Test run with' "$$core_log"; fi; \
	[ $$app -eq 0 ] && [ $$core_status -eq 0 ]
	Tools/run step-time run system-ui Tools/run system-ui-check '$(SIM)' $(DERIVED_DATA) $(CACHE_XCCONFIG)
	@Tools/run check-stamp record test "$$(cat $(TEST_TREE))" $(DERIVED_DATA)
	@Tools/run keep-checked-app "$$(cat $(TEST_TREE))" $(DERIVED_DATA)
endif

## シミュレーターのハードウェアキーボードを外してソフトウェアキーボードを出す（KEYBOARD=hardwareで再接続する）
## SIMを省くと、このworktreeが借りている端末で行う。端末の選び方はONLYを付けたmake testと同じ
## 例: make sim-keyboard
KEYBOARD ?= software
sim-keyboard:
	@sim=$$(Tools/run sim leased '$(SIM)') && swift Tools/sim-keyboard.swift "$$sim" $(KEYBOARD)

## シナリオの端末に入れるSciaを、Release構成でビルドする。デバッグ版はホームにデバッグメニューのボタンを出し、使う人が触らない画面に入れてしまうため
SCENARIO_APP := $(DERIVED_DATA)/Build/Products/Release-iphonesimulator/Scia.app
scenario-build: generate
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -configuration Release -destination '$(SIM_DESTINATION)' -derivedDataPath $(DERIVED_DATA) ARCHS=$(SIM_ARCH) build

## 初めて使う人として触るエージェントのための、外へ出ないMastodonと専用の端末（Scia Scenario）を用意する。何度走らせても同じ状態になる
## Mastodonのデータは毎回、流し込んでyouでログインした直後のスナップショットに戻す。DockerとAXe（brew install cameroncooke/axe/axe）が要る
scenario-setup: scenario-build
	Tools/run scenario-setup '$(SCENARIO_APP)'

## 1人分を始める前に、Mastodonのデータをスナップショットに戻し、専用の端末のSciaを入れ直す。Keychainは残すので、youでログインした状態から始まる
scenario-reset: scenario-build
	Tools/run scenario-reset '$(SCENARIO_APP)'

## 1人分を走らせる。リセットしてから、何も知らないエージェントをPERSONAの役で初めて使う人として触らせ、報告を~/scia-scenario/runs/に残す
## 役はTools/scenario/personas/にある。claude -pを使うので、利用枠を使う
## 例: make scenario-run PERSONA=literal
scenario-run: scenario-build
	Tools/run scenario-run '$(SCENARIO_APP)' '$(PERSONA)'

## 実機向けのReleaseビルドをアーカイブする。署名のチームはConfig/Local.xcconfigのDEVELOPMENT_TEAMから読む
## App Store Connectは、同じバージョンで前に上げたものより大きいビルド番号しか受け付けないため、ビルド番号をアーカイブしたUTCの日時（例: 20261103.124500）にする
## App Store Connectは区切りごとの数を整数として出す（20261104.025903は20261104.25903になる）ので、設定の「情報」に出す値と同じ表記になるよう、時刻の先頭の0を落としてから渡す
## APPLE_AUTHには、Xcodeにサインインしていない環境（GitHub Actions）で、App Store ConnectのAPIキーを渡すxcodebuildの引数を入れる（.github/workflows/testflight.yml）
ARCHIVE := $(DERIVED_DATA)/Scia.xcarchive
APPLE_AUTH ?=
archive: generate
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -configuration Release -destination 'generic/platform=iOS' -derivedDataPath $(DERIVED_DATA) -archivePath $(ARCHIVE) -allowProvisioningUpdates $(APPLE_AUTH) CURRENT_PROJECT_VERSION=$$(date -u +%Y%m%d.%H%M%S | sed -E 's/\.0+([0-9])/.\1/') archive

## アーカイブしてApp Store Connectへ上げる。処理が終わるとTestFlightに出る
## 出せるのは、ローカルのmainの先端で、作業ツリーに変更がないときだけ（Tools/run testflight-guard）
testflight:
	@Tools/run testflight-guard
	@$(MAKE) --no-print-directory archive
	xcodebuild -exportArchive -archivePath $(ARCHIVE) -exportOptionsPlist Config/ExportOptions.plist -exportPath $(DERIVED_DATA)/export -allowProvisioningUpdates $(APPLE_AUTH)

## make testflightで上げたビルドを、処理が終わるのを待って外部テストのグループに足し、TestFlight App Reviewに出す（Tools/testflight-external.swift）
## 外部グループの名前、What to Testを書いたファイル、APIキーは、環境変数（TESTFLIGHT_EXTERNAL_GROUP、WHAT_TO_TEST_PATH、APP_STORE_CONNECT_KEY_PATH、APP_STORE_CONNECT_KEY_ID、APP_STORE_CONNECT_ISSUER_ID）で渡す
testflight-external:
	swift Tools/testflight-external.swift $(ARCHIVE)

## プロモーション動画の素材を、シナリオのUIテストを走らせながら撮る（docs/promo-video.md）。SIMにはシミュレーターか実機の名前を渡す
## 例: make promo SIM='Scia 1'
SCENARIO ?= StreamingDemoUITests/testStreamingDemo
OUT ?= $(DERIVED_DATA)/promo.mp4
promo: generate
	Tools/run promo-record '$(SIM)' $(SCENARIO) '$(OUT)'

## READMEのスクリーンショットを、シナリオのUIテストを走らせて撮り、docs/imagesに書き出す（docs/promo-video.md）。撮り直したらcommitする
## 例: make readme-screenshots SIM='Scia 1'
readme-screenshots: generate
	Tools/run readme-screenshots '$(SIM)'

## READMEに載せるアイコンの画像を、.iconから書き出す。アイコンを変えたら書き出し直してcommitする
## ライトは通常時の外観、ダークはホーム画面のダークモードと同じ外観にする。128ptで表示するので、App Storeのアイコンと同じ1024pxで書き出し、ロスレスWebPにする
## cwebpはbrew install webpで入れる
ICTOOL = $(shell xcode-select -p)/../Applications/Icon Composer.app/Contents/Executables/ictool
readme-icons:
	mkdir -p docs/images
	tmp=$$(mktemp -d) && \
	'$(ICTOOL)' App/Resources/AppIcon.icon --export-image --output-file $$tmp/light.png --platform iOS --rendition Default --width 1024 --height 1024 --scale 1 >/dev/null && \
	'$(ICTOOL)' App/Resources/AppIcon.icon --export-image --output-file $$tmp/dark.png --platform iOS --rendition Dark --width 1024 --height 1024 --scale 1 >/dev/null && \
	cwebp -quiet -lossless -z 9 $$tmp/light.png -o docs/images/icon-light.webp && \
	cwebp -quiet -lossless -z 9 $$tmp/dark.png -o docs/images/icon-dark.webp && \
	rm -r $$tmp

## ログイン画面の補完に使うサーバーのリストを、FediDBのデータセットから作り直す。GitHub Actionsが週1回走らせてPRにする
update-known-servers:
	Tools/run update-known-servers

## 変更を報告する前に通すべき検証
## 通ったら、確かめた作業ツリーの中身を記録する
## $(MAKE)を含む行はmake -nでも走るので、記録する処理はその行に入れない。入れると、何も確かめないmake -n checkで中身を記録してしまう
## make -i checkは失敗を無視して最後まで進むので、通っていない中身も記録してしまう。失敗の無視はわざと保証を外す操作で、ふだんの手順では使わないので止めない
## 別のMacで実行し、届かないときだけローカルの空いている枠で実行する（docs/test-dispatch.md）。ローカルではcheck-here
CHECK_TREE := $(DERIVED_DATA)/check-tree
check:
	@Tools/run test-dispatch dispatch check '' ''

check-here:
	@mkdir -p $(DERIVED_DATA) && Tools/run check-stamp tree > $(CHECK_TREE)
	@$(MAKE) --no-print-directory check-steps
	@Tools/run check-stamp record check "$$(cat $(CHECK_TREE))"
	@Tools/run keep-checked-app "$$(cat $(CHECK_TREE))" $(DERIVED_DATA)

## lint、SciaCoreのテスト、キャッシュのパッケージのテスト、lintの規則のテスト、アプリのビルドは互いを待たないので、並べて走らせる。いちばん長いアプリのビルドを先に始める。
## 出力が混ざるので、lintとテストは対象ごとのログに書き、全部終わってから、落ちた対象だけ見出しを付けてその出力を出す（Tools/run check-logged）
CHECK_TESTS := test-core test-memory-cache test-lint test-tools check-app-info check-proto
CHECK_LOGS := $(DERIVED_DATA)/check-logs
check-steps:
	@rm -rf $(CHECK_LOGS)
	@$(MAKE) --no-print-directory -j4 warnings index-lint logged-lint $(addprefix logged-,$(CHECK_TESTS)); status=$$?; cat $(CHECK_LOGS)/*.failed 2>/dev/null; exit $$status
	@$(MAKE) --no-print-directory check-strings

## アプリのビルドが書いたインデックスで、読む型（AppearanceReads）の使わないプロパティを、型まで突き合わせて探す（Tools/SciaLintのscia-index-lint）。
## 今の中身のインデックスを読むよう、いつもビルドしてから調べる（COMPILATION_CACHE）
index-lint: build
	Tools/run scia-lint-tool run scia-index-lint . $(DERIVED_DATA)/Index.noindex/DataStore

logged-%:
	@Tools/run check-logged $(CHECK_LOGS) $* $(MAKE) --no-print-directory $*

## make checkとmake testを両方走らせる。アプリのビルドと警告の検査を済ませてから、checkの残り（lintとmacOSのテスト）をmake testと同時に走らせる。
## 同時に走らせるとmake testは1割ほど遅くなるが、checkの残りの40〜50秒がmake testの裏に隠れるので、続けて走らせるより30秒ほど早く終わる。
## 端末の選び方はmake testと同じ。通ったものだけ、確かめた作業ツリーの中身を記録する（make testの分はmake testが記録する）。
## checkの残りの出力は、make testの出力と混ざらないようファイルに書き、落ちたときだけ、落ちた対象の見出しの付いた出力（Tools/run check-logged）を出す。
## 中断されたら、どちらも停止して終了を待つ。フォアグラウンドで実行すると、シェルはそれが終わるまでシグナルを処理しないので、どちらもバックグラウンドで実行して待つ。
## makeはシグナルを子プロセスに伝播しないので、どちらもset -mで別のプロセスグループにして起動し、グループごと停止する。子のmakeだけを止めると、その先のmake test-on-simやxcodebuildが残る
CHECK_REST_LOG := $(DERIVED_DATA)/check-rest.log
CHECK_REST_STATUS := $(DERIVED_DATA)/check-rest-status
TEST_STATUS := $(DERIVED_DATA)/test-status
## SIMもONLYもなければ別のMacで実行し、届かないときだけローカルの空いている枠で実行するので、端末は借りなくてよい（docs/test-dispatch.md）。ローカルではcheck-test-here
check-test:
	@Tools/run test-dispatch dispatch check-test '$(SIM)' '$(ONLY)'

check-test-here: generate
	@mkdir -p $(DERIVED_DATA) && Tools/run check-stamp tree > $(CHECK_TREE)
	@Tools/run step-time run warnings $(MAKE) --no-print-directory warnings index-lint
	@$(MAKE) --no-print-directory check-strings
	@rm -rf $(CHECK_REST_STATUS) $(TEST_STATUS) $(CHECK_LOGS); \
	stop() { kill -TERM -- -$$rest -$$tests 2>/dev/null; wait; exit $$1; }; \
	trap 'stop 129' HUP; trap 'stop 130' INT; trap 'stop 143' TERM; \
	set -m; \
	Tools/run step-time run check-rest $(MAKE) --no-print-directory -j4 logged-lint $(addprefix logged-,$(CHECK_TESTS)) > $(CHECK_REST_LOG) 2>&1 & rest=$$!; \
	Tools/run step-time run test $(MAKE) --no-print-directory test-here SIM='$(SIM)' & tests=$$!; \
	set +m; \
	wait $$tests; echo $$? > $(TEST_STATUS); wait $$rest; echo $$? > $(CHECK_REST_STATUS)
	@if [ "$$(cat $(CHECK_REST_STATUS))" = 0 ]; then Tools/run check-stamp record check "$$(cat $(CHECK_TREE))"; else cat $(CHECK_LOGS)/*.failed 2>/dev/null; echo "make checkのlintかmacOSのテストが落ちました。出力は$(CHECK_REST_LOG)"; fi
	@[ "$$(cat $(CHECK_REST_STATUS))" = 0 ] && [ "$$(cat $(TEST_STATUS))" = 0 ]

hooks:
	ln -sfn ../../Tools/git-hooks/reference-transaction "$$(git rev-parse --git-common-dir)/hooks/reference-transaction"
	ln -sfn ../../Tools/git-hooks/commit-msg "$$(git rev-parse --git-common-dir)/hooks/commit-msg"

## 毎朝4:50にローカルのmainをoriginへpushし、TestFlightのWhat to Testを作るLaunchAgentを入れる。以前の設定もこのコマンドで更新する。外すのはscheduled-push-uninstall
## Codexのユーザー設定で選んだproviderでgpt-6.2-solを使う。Actionsの読み取り・リポジトリ変数の読み書きができるghが必要。5:00の配布に間に合わなければCIでAPIを使って生成する
scheduled-push:
	Tools/run scheduled-push install

scheduled-push-uninstall:
	Tools/run scheduled-push uninstall

## メニューの既定の並びを編集するページを、今の項目の名前と既定の並びを入れてDerivedData/menu-editor.htmlに書き出す。書き出したJSONはPackages/SciaCore/Sources/SciaCore/Settings/Resources/menu-defaults.jsonに置く
menu-editor:
	swift run --package-path Tools/MenuEditor --quiet menu-editor Tools/MenuEditor/editor.html $(DERIVED_DATA)/menu-editor.html

clean:
	rm -rf $(DERIVED_DATA) $(PROJECT) Packages/SciaCore/.build Packages/MemoryCache/.build Packages/TextKit2Label/.build Tools/SciaLint/.build Tools/MenuEditor/.build
	@if [ -f "$$(git rev-parse --git-common-dir 2>/dev/null)/scia-remote-test.conf" ]; then echo '別のMacでビルドした結果とコンパイルキャッシュは残っています'; fi
