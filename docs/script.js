// Démonstrations de la page. Aucune donnée ne sort d'ici.
const $ = (id) => document.getElementById(id);

// ---- La serrure s'ouvre quand la fenêtre est assez visible
{
  const frame = document.querySelector(".window");
  new IntersectionObserver(([entry], observer) => {
    if (entry.isIntersecting) { frame.classList.add("open"); observer.disconnect(); }
  }, { threshold: 0.35 }).observe(frame);
}

// ---- Formulaire rempli en deux clics
{
  const form = $("demo"), user = $("demo-user"), password = $("demo-password"), menu = $("demo-menu"), result = $("demo-result");
  const pick = menu.querySelector("button");
  const open = (field) => {
    if (user.value) return;
    menu.style.top = `${field.offsetTop + field.offsetHeight + 6}px`;
    menu.style.left = `${field.offsetLeft}px`;
    menu.hidden = false;
  };
  for (const field of [user, password]) {
    field.addEventListener("focus", () => open(field));
    field.addEventListener("click", () => open(field));
    field.addEventListener("keydown", (event) => { if (event.key === "ArrowDown" && !menu.hidden) { event.preventDefault(); pick.focus(); } });
  }
  form.addEventListener("keydown", (event) => { if (event.key === "Escape") menu.hidden = true; });
  document.addEventListener("click", (event) => { if (!form.contains(event.target)) menu.hidden = true; });
  pick.addEventListener("click", () => {
    user.value = "awa@exemple.com";
    password.value = "exemple-fictif-20";
    menu.hidden = true;
    result.textContent = "Rempli. À toi d'envoyer.";
    form.querySelector(".submit").focus({ preventScroll: true });
  });
  form.addEventListener("submit", (event) => {
    event.preventDefault();
    if (!user.value) { result.textContent = "Clique d'abord dans un champ."; return; }
    result.textContent = "Connexion réussie, sans rien taper. ";
    const again = Object.assign(document.createElement("button"), { type: "button", textContent: "Recommencer" });
    again.onclick = () => { user.value = password.value = result.textContent = ""; };
    result.append(again);
  });
}

// ---- Trouver la fausse adresse
{
  const buttons = [...document.querySelectorAll(".addresses button")], result = $("spot-result");
  for (const button of buttons) button.addEventListener("click", () => {
    const found = button.dataset.fake === "true", fake = buttons.find((b) => b.dataset.fake === "true");
    fake.innerHTML = "impots.exemp<mark>1</mark>e.com";
    for (const b of buttons) b.disabled = true;
    result.innerHTML = `<p><strong></strong>Un « 1 » remplace le « l ». Dans la barre d'adresse, en petit, c'est facile à manquer. Si tu tapes un mot de passe du coffre sur la fausse page, Amana ouvre une alerte avec les deux adresses et retient le premier envoi du formulaire.</p>`;
    result.querySelector("strong").textContent = found ? "Bien vu." : "Celle-ci est la vraie.";
  });
}
