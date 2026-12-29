import type { Register } from 'claude-code'
import { compile, replaceStream, type DisplayRule } from './replace'

// 造語の検査（Tools/run check-coined-words）と同じ一覧を読み、置き換え先が1つに決まる語（`display`のあるもの）だけを使う。
// T3 Codeはmodの描画（ui.render）を出さないので、応答が届く時点で置き換える。保存される会話と、次からモデルが読む文も置き換わる。
// セッションの作業ディレクトリはリポジトリのサブフォルダーのことがあるので、modの置き場所（<リポジトリ>/.claude/skills/<mod>）から辿る
let rules: ReturnType<typeof compile> = []

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    try {
      const list = JSON.parse(await $.fs.read(`${$.plugin.root}/../../../Tools/coined-words.json`)) as DisplayRule[]
      rules = compile(list.filter(rule => rule.display !== undefined))
    } catch (error) {
      $.ui.log(`造語の一覧を読めなかったので、置き換えない: ${error instanceof Error ? error.message : String(error)}`)
    }
    return next(e)
  })

  on('turn.step', async function* ($, e, next) {
    // subagentの応答は親のモデルだけが読む
    if (e.agentId !== undefined) return yield* next(e)

    return yield* replaceStream(next(e), rules)
  })
}
