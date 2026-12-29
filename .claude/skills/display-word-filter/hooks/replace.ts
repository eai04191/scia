export type DisplayRule = { pattern: string; display: string; allowed?: readonly string[] }

type Compiled = { display: string; pattern: RegExp; allowed: RegExp[] }

export const compile = (rules: readonly DisplayRule[]): Compiled[] =>
  rules.map(rule => ({
    display: rule.display,
    pattern: new RegExp(rule.pattern, 'gmu'),
    allowed: (rule.allowed ?? []).map(a => new RegExp(a, 'gmu')),
  }))

function replace(text: string, rules: readonly Compiled[]): string {
  for (const rule of rules) {
    const spans = rule.allowed.flatMap(a => [...text.matchAll(a)].map(m => [m.index, m.index + m[0].length] as const))
    const matches = [...text.matchAll(rule.pattern)].filter(m => !spans.some(([start, end]) => start <= m.index && m.index < end))
    for (const m of matches.reverse()) {
      text = text.slice(0, m.index) + rule.display + text.slice(m.index + m[0].length)
    }
  }
  return text
}

// コードスパン（バッククォートの数がそろうまで）、リンク先、URLは、コピーしたり開いたりするので置き換えない
const KEEP = /(`+)[^`]*?(?:`(?!`)[^`]*?)*?\1(?!`)|\]\([^)\s]*(?:\s+"[^"]*")?\)|<?https?:\/\/[^\s<>)]+>?/gu

function replaceOutsideCode(line: string, rules: readonly Compiled[]): string {
  let out = ''
  let last = 0
  for (const m of line.matchAll(KEEP)) {
    out += replace(line.slice(last, m.index), rules) + m[0]
    last = m.index + m[0].length
  }
  return out + replace(line.slice(last), rules)
}

/**
 * 流れてくる文を、行がそろうごとに置き換える。語が断片の境目で割れるため、行の途中はflushまで返さない。
 * コードブロックの中と、行の中のコード、リンク先、URLは置き換えない。
 */
export function createReplacer(rules: readonly Compiled[]) {
  let fence: string | undefined
  let rest = ''

  const replaceLine = (line: string): string => {
    const open = /^\s*(`{3,}|~{3,})/.exec(line)?.[1]
    if (fence === undefined && open !== undefined) {
      fence = open
      return line
    }
    if (fence !== undefined) {
      if (line.trim().startsWith(fence)) fence = undefined
      return line
    }
    return replaceOutsideCode(line, rules)
  }

  return {
    push(text: string): string {
      const lines = (rest + text).split('\n')
      rest = lines.pop() ?? ''
      return lines.map(line => `${replaceLine(line)}\n`).join('')
    },
    flush(): string {
      const line = rest
      rest = ''
      return line === '' ? '' : replaceLine(line)
    },
  }
}

type TextChunk = { kind: 'text'; index: number; text: string }

/** 応答の断片のうち、本文だけを行ごとに置き換えて流す。 */
export async function* replaceStream<C extends { kind: string }, R>(
  stream: AsyncGenerator<C | TextChunk, R>,
  rules: readonly Compiled[],
): AsyncGenerator<C | TextChunk, R> {
  let index: number | undefined
  let replacer = createReplacer(rules)
  // engineの断片は、ブロックの終わりのことも、行の途中に挟まっただけのこともある。どちらかは次の断片で分かる
  let waiting: (C | TextChunk)[] = []

  function* settle() {
    const text = replacer.flush()
    if (index !== undefined && text !== '') yield { kind: 'text', index, text } satisfies TextChunk
    yield* waiting
    waiting = []
  }

  for (;;) {
    let step: IteratorResult<C | TextChunk, R>
    try {
      step = await stream.next()
    } catch (error) {
      yield* settle()
      throw error
    }
    if (step.done) {
      yield* settle()
      return step.value
    }
    const chunk = step.value
    if (chunk.kind === 'engine') {
      waiting.push(chunk)
      continue
    }
    if (!isText(chunk)) {
      yield* settle()
      yield chunk
      continue
    }
    if (chunk.index === index) {
      yield* waiting
      waiting = []
    } else {
      yield* settle()
      index = chunk.index
      replacer = createReplacer(rules)
    }
    const text = replacer.push(chunk.text)
    if (text !== '') yield { ...chunk, text }
  }
}

const isText = (chunk: { kind: string }): chunk is TextChunk => chunk.kind === 'text'
