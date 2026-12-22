'use strict'

const { spawn } = require('node:child_process')
const path = require('node:path')
const curl = path.join(process.env.SystemRoot || 'C:\\Windows', 'System32', 'curl.exe')
const maxLimit = 4 * 1024 * 1024

function cancelled() {
  const error = new Error('测速已取消。')
  error.name = 'AbortError'
  return error
}

async function measure(port, signal, limit = maxLimit) {
  if (signal?.aborted) throw cancelled()
  if (!Number.isInteger(port) || port < 1 || port > 65535) throw new Error('代理端口无效。')
  if (!Number.isInteger(limit) || limit < 1 || limit > maxLimit) throw new Error('测速流量限制无效。')
  const target = 'https://speed.cloudflare.com/__down?bytes=' + limit

  const args = [
    '-q', '--silent', '--fail', '--noproxy', '', '--proxy', 'http://127.0.0.1:' + port,
    '--max-time', '12', '--max-filesize', String(limit),
    '--write-out', '%{stderr}%{http_code}\\n%{size_download}\\n%{time_total}\\n%{content_type}',
    target
  ]
  let bytes = 0, prefix = '', stats = ''
  const code = await new Promise((resolve, reject) => {
    // curl 自行限时并输出统计，额外一秒仅用于进程退出。
    const child = spawn(curl, args, { windowsHide: true, signal, timeout: 13000, stdio: ['ignore', 'pipe', 'pipe'] })
    child.once('error', () => reject(signal?.aborted ? cancelled() : new Error('无法运行系统 curl.exe。')))
    child.once('close', resolve)
    // 只保留短前缀以识别伪装成测试文件的 HTML，数据不落盘。
    child.stdout.on('data', chunk => {
      bytes += chunk.length
      if (bytes > limit) child.kill()
      if (prefix.length < 512) prefix += chunk.toString('latin1', 0, 512 - prefix.length)
    })
    child.stderr.on('data', chunk => {
      if (stats.length < 1024) stats += chunk.toString('latin1', 0, 1024 - stats.length)
    })
  })
  if (signal?.aborted) throw cancelled()
  const [status, size, total, type = ''] = stats.split(/\r?\n/)
  const seconds = Number(total)
  const partial = code === 28
  if (code === 63 || bytes > limit) throw new Error('测速文件超出大小限制。')
  if (/^[1-5]\d\d$/.test(status) && status !== '200') throw new Error('测速服务返回 HTTP ' + status + '。')
  if (partial && !bytes) throw new Error('测速超时，未收到数据。')
  if (code !== 0 && !partial) throw new Error('测速下载失败，请检查连接。')
  if (/html/i.test(type) || /<(?:!doctype\s+html|html|head|body|title)\b/i.test(prefix)) {
    throw new Error('测速服务返回了网页。')
  }
  if (status !== '200' || bytes !== Number(size) || (!partial && bytes !== limit) ||
      !Number.isFinite(seconds) || seconds <= 0) throw new Error('测速数据不完整。')
  // time_total 包含建连与 TLS 握手时间，保留十进制 Mbps 原始值。
  return { bytes, seconds, mbps: bytes * 8 / seconds / 1e6, partial }
}

module.exports = { measure }
