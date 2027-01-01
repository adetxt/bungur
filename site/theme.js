// Runs before the page is drawn, so that a saved theme never flashes the other one.
try { if (localStorage.getItem("theme") === "light") document.documentElement.dataset.theme = "light" } catch {}
document.documentElement.classList.add("js")
