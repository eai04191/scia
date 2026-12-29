// 応答を置き換えるmod（.claude/skills/display-word-filter）が、Tools/coined-words.jsonの置き換え先のある規則を、コードの外だけに当てることのテスト。
// modのテストからはプラグインのフォルダーの外の一覧を読めないので、nodeで置き換えの処理と実際の一覧を読み込む
import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { compile, createReplacer, replaceStream } from '../../.claude/skills/display-word-filter/hooks/replace.ts'

// 応答は断片で届くので、sizeごとに切って渡す
const replaceIn = (text, rules, size) => {
  const replacer = createReplacer(rules)
  let out = ''
  for (let i = 0; i < text.length; i += size) out += replacer.push(text.slice(i, i + size))
  return out + replacer.flush()
}

const list = JSON.parse(readFileSync(new URL('../coined-words.json', import.meta.url), 'utf8'))

test('置き換え先のある規則は、JavaScriptの正規表現として読める', () => {
  for (const rule of list) {
    assert.doesNotThrow(() => compile([{ pattern: rule.pattern, display: '', allowed: rule.allowed }]), rule.name)
  }
})

test('名詞の用法だけを置き換え、コードの中と別の意味の語は残す', () => {
  const rules = compile(list.filter(rule => rule.display !== undefined))
  const cases = [
    ['この直しと試しの変更', 'この修正と試行の変更'], // coined-words: allow
    ['見直しを試してみる、試しながら進める、試し方、直しつつ', '見直しを試してみる、試しながら進める、試し方、直しつつ'],
    ['その窓の木を畳んで', 'そのウィンドウのツリーを折りたたんで'], // coined-words: allow
    ['折り畳む', '折りたたむ'], // coined-words: allow
    ['窓辺と季節と窓口', '窓辺と季節と窓口'], // coined-words: allow
    ['共通部品と部品カタログ、本文より下の部品', '共通コンポーネントとコンポーネントカタログ、本文より下の部品'], // coined-words: allow
    ['確かめの行、変えたときの確かめ。確かめる、確かめやすい', '確認の行、変えたときの確認。確かめる、確かめやすい'], // coined-words: allow
    ['`Tools/試し.py`の直し', '`Tools/試し.py`の修正'], // coined-words: allow
    ['```\n直しの例\n```\n直しの例', '```\n直しの例\n```\n修正の例'], // coined-words: allow
    ['``Tools/窓/一覧.txt``の窓', '``Tools/窓/一覧.txt``のウィンドウ'], // coined-words: allow
    ['[窓の説明](https://example.com/窓)と<https://example.com/窓>、https://example.com/窓', '[ウィンドウの説明](https://example.com/窓)と<https://example.com/窓>、https://example.com/窓'], // coined-words: allow
    ['````\n```\n窓\n```\n````\n窓', '````\n```\n窓\n```\n````\nウィンドウ'], // coined-words: allow
    ['確かめと検証', '確認と検証'], // coined-words: allow
  ]
  for (const [input, expected] of cases) {
    for (const size of [1, 3, input.length]) assert.equal(replaceIn(input, rules, size), expected)
  }
})

test('そろった行は、応答の終わりを待たずに返す', () => {
  const replacer = createReplacer(compile(list.filter(rule => rule.display !== undefined)))
  assert.equal(replacer.push('この直'), '') // coined-words: allow
  assert.equal(replacer.push('し\n次の'), 'この修正\n')
  assert.equal(replacer.flush(), '次の')
})

const text = (value, index = 0) => ({ kind: 'text', index, text: value })
const engine = ref => ({ kind: 'engine', ref })

const run = async (chunks, error) => {
  const source = async function* () {
    yield* chunks
    if (error !== undefined) throw error
    return 'result'
  }
  const stream = replaceStream(source(), compile(list.filter(rule => rule.display !== undefined)))
  const out = []
  try {
    for (;;) {
      const step = await stream.next()
      if (step.done) return { out, result: step.value }
      out.push(step.value)
    }
  } catch (thrown) {
    return { out, thrown }
  }
}

test('行の途中に別の断片が挟まっても、割れた語とコードを見分ける', async () => {
  const { out, result } = await run([text('この直'), engine(1), text('しと`窓'), engine(2), text('`'), engine(3)]) // coined-words: allow
  assert.deepEqual(out, [engine(1), engine(2), text('この修正と`窓`'), engine(3)]) // coined-words: allow
  assert.equal(result, 'result')
})

test('ブロックの残りは、ブロックの終わりと次のブロックより前に流す', async () => {
  const { out } = await run([text('窓'), engine(1), engine(2), text('木', 1), engine(3), { kind: 'stop' }]) // coined-words: allow
  assert.deepEqual(out, [text('ウィンドウ'), engine(1), engine(2), text('ツリー', 1), engine(3), { kind: 'stop' }])
})

test('途中で失敗しても、届いた文を流してから失敗を伝える', async () => {
  const error = new Error('切断')
  const { out, thrown } = await run([text('一行目\n次の窓')], error) // coined-words: allow
  assert.deepEqual(out, [text('一行目\n'), text('次のウィンドウ')])
  assert.equal(thrown, error)
})
