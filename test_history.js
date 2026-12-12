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
assert.strictEqual(rows[1].quickNumber, 1)
assert.strictEqual(rows[3].quickNumber, 1)

const manyPins = Array.from({ length: 51 }, (_, i) => ({ type: "text", text: "pin " + i, pinned: true }))
manyPins.push({ type: "text", text: "latest" })
const longRows = History.displayRows(manyPins, "", 50)
assert.strictEqual(History.firstHistoryIndex(longRows), longRows.length - 1)
assert.strictEqual(longRows[longRows.length - 1].quickNumber, 1)
