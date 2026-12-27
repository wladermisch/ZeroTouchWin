// From LaunchKit, extended so that screen readers know whether the menu is open.
const toggle = document.querySelector("[data-mobile-toggle]");
const menu = document.querySelector("[data-navigation]");

function setMenu(open) {
  menu.classList.toggle("open", open);
  toggle.classList.toggle("active", open);
  toggle.setAttribute("aria-expanded", String(open));
}

toggle.addEventListener("click", () => setMenu(!menu.classList.contains("open")));
menu.addEventListener("click", (event) => { if (event.target.closest("a")) setMenu(false); });
document.addEventListener("click", (event) => {
  if (!toggle.contains(event.target) && !menu.contains(event.target)) setMenu(false);
});
document.addEventListener("keydown", (event) => {
  if (event.key === "Escape" && menu.classList.contains("open")) { setMenu(false); toggle.focus(); }
});
