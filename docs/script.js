// Démonstrations de la page. Aucune donnée ne sort d'ici.
const $ = (id) => document.getElementById(id);

// ---- Verre : les bords des petits éléments dévient le fond, comme une lentille.
// Seuls les navigateurs Chromium savent appliquer un filtre SVG au fond. Ailleurs, le flou du CSS reste en place.
if (navigator.userAgentData?.brands.some((b) => b.brand === "Chromium")) {
  const NS = "http://www.w3.org/2000/svg", svg = document.createElementNS(NS, "svg");
  svg.setAttribute("width", 0); svg.setAttribute("height", 0); svg.setAttribute("aria-hidden", "true"); svg.style.position = "absolute";
  document.body.append(svg);
  // Carte de déplacement : rouge = décalage horizontal, vert = vertical, 128 = aucun.
  const lensMap = (w, h, radius, depth) => {
    const canvas = Object.assign(document.createElement("canvas"), { width: w, height: h }), ctx = canvas.getContext("2d");
    const image = ctx.createImageData(w, h), cx = w / 2, cy = h / 2;
    for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) {
      const dx = x + .5 - cx, dy = y + .5 - cy, qx = Math.abs(dx) - cx + radius, qy = Math.abs(dy) - cy + radius;
      const mx = Math.max(qx, 0), my = Math.max(qy, 0), length = Math.hypot(mx, my);
      const inside = radius - length - Math.min(Math.max(qx, qy), 0);
      const k = Math.max(0, 1 - Math.max(inside, 0) / depth) ** 2;
      const nx = length ? mx / length : +(qx > qy), ny = length ? my / length : +(qy >= qx), i = (y * w + x) * 4;
      image.data[i] = 128 - Math.sign(dx) * nx * k * 127;
      image.data[i + 1] = 128 - Math.sign(dy) * ny * k * 127;
      image.data[i + 2] = 128; image.data[i + 3] = 255;
    }
    ctx.putImageData(image, 0, 0);
    return canvas.toDataURL();
  };
  document.querySelectorAll(".lens").forEach((element, index) => {
    new ResizeObserver(() => {
      const w = Math.round(element.offsetWidth), h = Math.round(element.offsetHeight);
      if (!w || !h) return;
      const id = `lens-${index}`, radius = Math.min(parseFloat(getComputedStyle(element).borderTopLeftRadius) || 0, h / 2);
      document.getElementById(id)?.remove();
      const filter = document.createElementNS(NS, "filter");
      filter.id = id;
      for (const [k, v] of Object.entries({ x: 0, y: 0, width: w, height: h, filterUnits: "userSpaceOnUse", primitiveUnits: "userSpaceOnUse", "color-interpolation-filters": "sRGB" })) filter.setAttribute(k, v);
      filter.innerHTML = `<feImage href="${lensMap(w, h, radius, h * .42)}" x="0" y="0" width="${w}" height="${h}" result="map"/>
        <feGaussianBlur in="SourceGraphic" stdDeviation="2.5" result="soft"/>
        <feDisplacementMap in="soft" in2="map" scale="${h * .9}" xChannelSelector="R" yChannelSelector="G"/>`;
      svg.append(filter);
      element.style.backdropFilter = `url(#${id}) saturate(1.5) brightness(1.12)`;
    }).observe(element);
  });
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
    result.innerHTML = `<p><strong></strong>Un « 1 » remplace le « l ». Dans la barre d'adresse, en petit, c'est facile à manquer. Si tu tapes un mot de passe du coffre sur la fausse page, Amana ouvre une alerte avec les deux adresses et retient le premier envoi du formulaire.</p>`;
    result.querySelector("strong").textContent = found ? "Bien vu." : "Celle-ci est la vraie.";
  });
}
