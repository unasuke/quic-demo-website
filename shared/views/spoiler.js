const address = document.querySelector("#address");
document.querySelector(".spoiler").addEventListener("click", ({ currentTarget }) => {
  address.hidden = !address.hidden;
  currentTarget.textContent = address.hidden ? "Click to reveal" : "Hide";
});
