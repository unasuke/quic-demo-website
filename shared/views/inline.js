const address = document.querySelector("#address");
document.querySelector(".spoiler").addEventListener("click", ({ currentTarget }) => {
  address.hidden = !address.hidden;
  currentTarget.textContent = address.hidden ? "Click to reveal" : "Hide";
});

const units = [["day", 86400], ["hour", 3600], ["minute", 60], ["second", 1]];
for (const time of document.querySelectorAll("time")) {
  const seconds = Math.max(0, (Date.now() - Date.parse(time.dateTime)) / 1000);
  const [unit, size] = units.find(([, size]) => seconds >= size) ?? units.at(-1);
  time.after(` (${new Intl.RelativeTimeFormat("en").format(-Math.floor(seconds / size), unit)})`);
}
