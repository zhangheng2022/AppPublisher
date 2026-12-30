import { readFileSync } from 'node:fs'
import { catalog } from './releases.ts'

declare const data: ReturnType<typeof catalog>
export { data }

export default {
  watch: ['../releases.json'],
  load() {
    return catalog(JSON.parse(readFileSync('../releases.json', 'utf8').replace(/^\uFEFF/, '')))
  }
}
