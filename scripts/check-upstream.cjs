// The website and upstream main can change independently of the recorded baseline.
const {execFileSync} = require('node:child_process')
const {readFileSync} = require('node:fs')
const path = require('node:path')

function checkUpstream(root) {
  if (!root) throw Error('Pass the path to a Liquid Glass Git checkout')
  const pin = readFileSync(path.join(__dirname, '..', 'UPSTREAM_COMMIT'), 'utf8').trim()
  if (!/^[0-9a-f]{40}$/.test(pin)) throw Error('UPSTREAM_COMMIT must contain one full commit SHA')
  const git = (...args) => execFileSync('git', ['-C', root, ...args], {encoding: 'utf8'}).trim()
  if (git('rev-parse', '--show-prefix')) throw Error(`Expected the Git checkout root, got ${root}`)
  const head = git('rev-parse', '--verify', 'HEAD')
  if (head !== pin) throw Error(`Expected Liquid Glass ${pin}, found ${head} in ${root}`)
  if (process.env.REFERENCE_REVISION && process.env.REFERENCE_REVISION !== pin)
    throw Error('Unset REFERENCE_REVISION. UPSTREAM_COMMIT determines the reference revision.')
  if (git('status', '--porcelain', '--untracked-files=normal', '--', 'src'))
    throw Error(`Local changes under ${root}/src would alter the reference. Use a clean checkout.`)
  return head
}

module.exports = checkUpstream
if (require.main === module) {
  try {
    console.log(checkUpstream(process.argv[2]))
  } catch (error) {
    console.error(error.message)
    process.exitCode = 1
  }
}
