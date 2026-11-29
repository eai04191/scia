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

/** コードブロックの中と、行の中のコード、リンク先、URLは置き換えない。 */
export function replaceText(text: string, rules: readonly Compiled[]): string {
  let fence: string | undefined
  return text
    .split('\n')
    .map(line => {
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
    })
    .join('\n')
}
