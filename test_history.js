const assert = require("assert")
const History = require("./ClipboardHistory.js")

const pinned = { type: "text", text: "keep this pin", pinned: true }
const recent = { type: "text", text: "recent entry" }

assert.deepStrictEqual(History.clearHistory([pinned, recent]), [pinned])
