const assert = require("assert")
const History = require("./ClipboardHistory.js")

const pinned = { type: "text", text: "keep this pin", pinned: true }
const recent = { type: "text", text: "recent entry" }

assert.deepStrictEqual(History.clearHistory([pinned, recent]), [pinned])

const now = Date.now()
const day = 24 * 60 * 60 * 1000
const oldEntry = { type: "text", text: "expired", storedAt: now - 31 * day }
const recentEntry = { type: "text", text: "recent", storedAt: now - 29 * day }
const oldPin = { type: "text", text: "keep pin", pinned: true, storedAt: now - 365 * day }
const legacyEntry = { type: "text", text: "legacy" }
assert.deepStrictEqual(History.expireHistory([oldEntry, recentEntry, oldPin, legacyEntry], now, 30), [recentEntry, oldPin, legacyEntry])

const beforeUnpin = Date.now()
const unpinned = History.togglePinAt([oldPin], 0)[0]
assert.strictEqual(unpinned.pinned, false)
assert(unpinned.storedAt >= beforeUnpin)

const rows = History.displayRows([
  { type: "text", text: "pinned", pinned: true },
  { type: "text", text: "latest" }
], "", 50)
assert.strictEqual(History.firstHistoryIndex(rows), 3)
assert.strictEqual(rows[0].sectionCount, 1)
assert.strictEqual(rows[2].sectionCount, 1)
assert.strictEqual(rows[1].quickNumber, 1)
assert.strictEqual(rows[3].quickNumber, 1)

const filteredImages = History.displayRows([
  { type: "text", text: "png", pinned: true },
  { type: "image", path: "/tmp/demo.png", mime: "image/png" },
  { type: "image", path: "/tmp/demo.jpg", mime: "image/jpeg" }
], "png", 1, "IMG")
assert.strictEqual(filteredImages[1].index, 1)
assert.strictEqual(filteredImages[0].sectionCount, 1)
assert.strictEqual(History.displayRows(["plain"], "", 50, "URL").length, 0)

const manyPins = Array.from({ length: 51 }, (_, i) => ({ type: "text", text: "pin " + i, pinned: true }))
manyPins.push({ type: "text", text: "latest" })
const longRows = History.displayRows(manyPins, "", 50)
assert.strictEqual(History.firstHistoryIndex(longRows), longRows.length - 1)
assert.strictEqual(longRows[longRows.length - 1].quickNumber, 1)

const secretText = "API_KEY=sk-ant-api03-abcdefghijklmnopqrstuvwxyz0123456789"
const visibleSecretRow = History.displayRows([{ type: "text", text: secretText }], "", 50)[1]
assert.strictEqual(visibleSecretRow.previewText, secretText)
assert.strictEqual(visibleSecretRow.fullText, secretText)
assert.strictEqual(visibleSecretRow.contentKind, "TEXT")
const visiblePasswordRow = History.displayRows([{ type: "text", text: '{"password":"correct-horse-battery-staple"}' }], "", 50)[1]
assert.strictEqual(visiblePasswordRow.fullText, '{"password":"correct-horse-battery-staple"}')
assert.strictEqual(History.contentKind({ type: "text", text: "https://example.com" }), "URL")
assert.strictEqual(History.contentKind({ type: "text", text: "const answer = 42" }), "CODE")
assert.strictEqual(History.contentKind({ type: "image", path: "/tmp/image.png" }), "IMG")
assert.strictEqual(History.contentKind({ type: "text", text: "file:///tmp/example.txt" }), "FILE")

