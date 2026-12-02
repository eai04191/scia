import type { Register } from 'claude-code'
import { compile, replaceText, type DisplayRule } from './replace'

// 造語の検査（Tools/run check-coined-words）と同じ一覧を読み、置き換え先が1つに決まる語（`display`のあるもの）だけを使う。
// 描画だけを変え、保存される会話とモデルが読む文は変えない。
// セッションの作業ディレクトリはリポジトリのサブフォルダーのことがあるので、modの置き場所（<リポジトリ>/.claude/skills/<mod>）から辿る
let rules: ReturnType<typeof compile> = []

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    try {
      const list = JSON.parse(await $.fs.read(`${$.plugin.root}/../../../Tools/coined-words.json`)) as DisplayRule[]
      rules = compile(list.filter(rule => rule.display !== undefined))
    } catch (error) {
      $.ui.log(`造語の一覧を読めなかったので、表示を置き換えない: ${error instanceof Error ? error.message : String(error)}`)
    }
    return next(e)
  })

  on('ui.render', { component: 'AssistantMessage' }, ($, e, next) => {
    const text = replaceText(e.props.text, rules)
    return text === e.props.text ? next(e) : next({ ...e, props: { ...e.props, text } })
  })
}
