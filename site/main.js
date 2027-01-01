const $ = (q, from = document) => from.querySelector(q)
const $$ = (q, from = document) => [...from.querySelectorAll(q)]
const root = document.documentElement

// ---- screenshots, in the theme of the page
const SHOTS = {
  main: ["Bungur with a tab, a group of two tabs, and two terminals side by side showing a git diff and a test run",
    "Tabs run down the side, alone or in coloured groups. The title bar shows the branch and how many lines changed."],
  tree: ["The New Worktree panel with the branch name night-bus and the folder it will be made in",
    "Type a branch name, and Bungur makes the worktree and opens it in a new tab."],
  palette: ["The command palette with four commands that match the word tab",
    "Every action is in the palette, next to its key."],
  settings: ["The settings page, open at Appearance",
    "The settings page writes to a plain text file, which you can also edit by hand."],
}
let shot = "main"
const img = $("#shot img")
function showShot() {
  const at = w => `shots/${shot}-${root.dataset.theme}-${w}.webp`
  if (img.getAttribute("src") !== at(1240)) {
    img.srcset = `${at(1240)} 1240w, ${at(2480)} 2480w`
    img.src = at(1240)
  }
  img.alt = SHOTS[shot][0]
  $("#shot figcaption").textContent = SHOTS[shot][1]
}
const tabs = $$("[data-shot]")
function pickTab(tab) {
  shot = tab.dataset.shot
  for (const t of tabs) { t.setAttribute("aria-selected", t === tab); t.tabIndex = t === tab ? 0 : -1 }
  $("#shot").setAttribute("aria-labelledby", tab.id)
  showShot()
}
tabs.forEach((tab, i) => {
  tab.onclick = () => pickTab(tab)
  tab.onkeydown = e => {
    const to = { ArrowRight: i + 1, ArrowLeft: i - 1 + tabs.length, Home: 0, End: tabs.length - 1 }[e.key]
    if (to === undefined) return
    e.preventDefault()
    pickTab(tabs[to % tabs.length])
    tabs[to % tabs.length].focus()
  }
})

// ---- light and dark
function pickTheme(theme) {
  root.dataset.theme = theme
  for (const b of $$("[data-set-theme]")) b.setAttribute("aria-pressed", b.dataset.setTheme === theme)
  $("meta[name=theme-color]").content = theme === "dark" ? "#0c0c0c" : "#fbf8f6"
  showShot()
}
for (const b of $$("[data-set-theme]")) b.onclick = () => {
  pickTheme(b.dataset.setTheme)
  try { localStorage.setItem("theme", b.dataset.setTheme) } catch {}
}
pickTheme(root.dataset.theme)

// ---- keys
const system = /Linux|X11/.test(navigator.userAgent) && !/Android/.test(navigator.userAgent) ? "linux" : "mac"
function pickKeys(name) {
  $(".keys").dataset.show = name
  for (const b of $$("[data-keys]")) b.setAttribute("aria-pressed", b.dataset.keys === name)
}
for (const b of $$("[data-keys]")) b.onclick = () => pickKeys(b.dataset.keys)
pickKeys(system)

// ---- copy
for (const b of $$("[data-copy]")) b.onclick = async () => {
  const code = document.getElementById(b.dataset.copy)
  try {
    await navigator.clipboard.writeText(code.textContent)
    b.textContent = "Copied"
  } catch {
    getSelection().selectAllChildren(code)
    b.textContent = "Selected, now copy it"
  }
  setTimeout(() => { b.textContent = "Copy" }, 2000)
}

// ---- downloads: the page says there is no release until GitHub lists one with files
fetch("https://api.github.com/repos/adetxt/bungur/releases?per_page=5").then(r => r.ok ? r.json() : []).then(releases => {
  const release = releases.find(r => !r.prerelease)
  const files = release?.assets ?? []
  let found = 0
  for (const a of $$("[data-file]")) {
    const file = files.find(f => f.name.endsWith(a.dataset.file))
    if (file) { a.href = file.browser_download_url; found += 1 } else a.parentElement.hidden = true
  }
  if (!found) return
  $("[data-version]").textContent = release.tag_name.replace(/^v/, "")
  $("[data-release]").hidden = false
  $("[data-no-release]").hidden = true
  $("[data-main-action]").textContent = `Download for ${system === "linux" ? "Linux" : "Mac"}`
}).catch(() => {})

// ---- the street: src/street.blood of the app, in JavaScript
const ROWS = 11, BUS_W = 28, BUS_TOP = 5, GROUND = 9
const BUS = [
  "`__________________________`",
  "|[  ][  ][  ][  ][  ]|    \\`",
  "|____________________|_____\\",
  "|                    |    ( ",
  "'--( )-------------( )-----'",
]
const HOUSES = [[7, 6], [5, 8], [9, 5], [4, 7], [6, 5], [8, 7], [5, 6], [10, 8], [4, 5], [7, 7], [6, 8], [8, 6]]
const HOUSES_W = HOUSES.reduce((sum, [w]) => sum + w, 0)
const PAINTS = ["far", "near", "body", "light"]

// A number that looks random but is always the same for the same place.
const seen = new Map()
function chance(a, b) {
  const key = a * 1e6 + b
  let n = seen.get(key)
  if (n === undefined) {
    const u64 = x => BigInt.asUintN(64, x)
    let m = u64(BigInt(a) * 0x9E3779B97F4A7C15n + BigInt(b) * 0xC2B2AE3D27D4EB4Fn + 0x165667B19E3779F9n)
    m = u64((m ^ (m >> 29n)) * 0xBF58476D1CE4E5B9n)
    m ^= m >> 32n
    n = [Number(m % 100n), Number(m % 5n)]
    seen.set(key, n)
  }
  return n
}

function street(cols, frame) {
  const layers = PAINTS.map(() => Array.from({ length: ROWS }, () => Array(cols).fill(" ")))
  // A backquote lets what is behind show through.
  const put = (x, row, text, paint) => {
    for (let i = 0; i < text.length; i++) {
      if (text[i] === "`" || x + i < 0 || x + i >= cols) continue
      layers.forEach((layer, p) => { layer[row][x + i] = PAINTS[p] === paint ? text[i] : " " })
    }
  }
  const slow = Math.floor(frame / 8)
  for (let row = 0; row < 4; row++) for (let x = 0; x < cols; x++) {
    const n = chance(x, row)[0]
    if (n < 6 && (slow + n * 7) % 11 !== 0) put(x, row, n < 2 ? "+" : ".", "far")
  }
  put(cols - 6, 0, " _ ", "near")
  put(cols - 6, 1, "(_(", "near")
  for (let x = -(Math.floor(frame / 4) % HOUSES_W), n = 0; x < cols; n++) {
    const house = n % HOUSES.length, [w, h] = HOUSES[house], top = GROUND - h
    put(x, top, "`" + "_".repeat(w - 2) + "`", "far")
    for (let row = top + 1; row < GROUND; row++) {
      put(x, row, "|" + " ".repeat(w - 2) + "|", "far")
      for (let k = 1; k < w - 1; k += 2)
        if (chance(house * 16 + k, row * 64 + Math.floor((frame + k * 31) / 160) % 4)[1] < 2) put(x + k, row, ":", "far")
    }
    x += w
  }
  put(0, GROUND, "_".repeat(cols), "near")
  const near = cols + 60
  const lamp = cols - frame % near, stop = cols - (frame + Math.floor(near / 2)) % near
  put(lamp, 2, "`___`", "near")
  put(lamp, 3, "o```|", "light")
  for (let row = 3; row <= GROUND; row++) put(lamp + 4, row, "|", "near")
  put(stop, 3, "[TERMINAL]", "light")
  for (let row = 4; row <= GROUND; row++) put(stop + 4, row, "||", "near")
  for (let k = 0; k < cols; k++) if ((k + frame * 2) % 9 < 5) put(k, ROWS - 1, "=", "near")

  const x = Math.floor((cols - BUS_W) / 2) + 1
  BUS.forEach((line, i) => put(x, BUS_TOP + i, line, "body"))
  put(x + 23, BUS_TOP + 1, Math.floor(frame / 5) % 2 === 0 ? ">_" : ">", "light")
  put(x + 5, BUS_TOP + 3, "B U N G U R", "light")
  put(x + 27, BUS_TOP + 3, Math.floor(frame / 2) % 2 === 0 ? "*- - -" : "* - - ", "light")
  for (const wheel of [4, 20]) put(x + wheel, BUS_TOP + 4, "|/-\\"[frame % 4], "light")
  for (let k = 0; k < 3; k++) {
    const age = (Math.floor(frame / 2) + k * 2) % 6
    put(x - 1 - age, GROUND - 1 - Math.floor(age / 3), "oo..``"[age], "near")
  }
  return layers.map(layer => layer.map(row => row.join("")).join("\n"))
}

const road = $(".road")
const sheets = PAINTS.map(p => { const pre = document.createElement("pre"); pre.className = p; road.append(pre); return pre })
let cols = 0, frame = 30, timer = 0, visible = true
const calm = matchMedia("(prefers-reduced-motion: reduce)")
let driving = !calm.matches

const draw = () => street(cols, frame).forEach((text, i) => { sheets[i].textContent = text })
function measure() {
  const probe = document.createElement("pre")
  probe.style.right = "auto"
  probe.textContent = "0".repeat(100)
  road.append(probe)
  const letter = probe.getBoundingClientRect().width / 100
  probe.remove()
  cols = Math.min(Math.max(Math.ceil(road.clientWidth / letter), 20), 400)
  draw()
}
function run() {
  clearInterval(timer)
  if (driving && visible && !document.hidden) timer = setInterval(() => { frame += 1; draw() }, 100)
  $("[data-bus]").textContent = driving ? "Stop the bus" : "Start the bus"
}
$("[data-bus]").onclick = () => { driving = !driving; run() }
calm.onchange = () => { driving = !calm.matches; run() }
document.addEventListener("visibilitychange", run)
new IntersectionObserver(([e]) => { visible = e.isIntersecting; run() }).observe(road)
new ResizeObserver(measure).observe(road)
run()
