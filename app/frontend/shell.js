// shell.js — the rail as a sheet below 1024px. Navigation itself (views,
// active link) is app.js's; this only opens and closes the sheet.
const shell = document.getElementById("shell");
const button = document.getElementById("menu-btn");
const setOpen = (open) => {
  shell.classList.toggle("open", open);
  button.setAttribute("aria-expanded", String(open));
};
button.addEventListener("click", () => setOpen(!shell.classList.contains("open")));
document.getElementById("scrim").addEventListener("click", () => setOpen(false));
document.querySelectorAll(".rail a").forEach((link) => link.addEventListener("click", () => setOpen(false)));
document.addEventListener("keydown", (event) => { if (event.key === "Escape") setOpen(false); });
