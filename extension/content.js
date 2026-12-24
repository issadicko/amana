// Affiche un bouton dans le champ de connexion actif et signale l'envoi d'un mot de passe.
// Ce script ne reçoit jamais de mot de passe : le bouton ouvre seulement le menu de l'extension, hors de la page.
(() => {
  // Après une mise à jour de l'extension, l'ancien script reste dans la page mais ne peut plus parler à personne.
  const send = (message) => { if (chrome.runtime?.id) chrome.runtime.sendMessage(message).catch(() => {}); };

  // ---- Bouton
  let holder, target;
  const button = () => {
    if (holder) return holder;
    holder = document.createElement("div");
    holder.style.cssText = "all:initial;position:fixed;z-index:2147483647;display:none";
    const root = holder.attachShadow({ mode: "closed" });
    root.innerHTML = `<style>
      button{all:unset;box-sizing:border-box;display:grid;place-items:center;width:24px;height:24px;border-radius:6px;background:#0a6b4c;cursor:pointer}
      button:hover{background:#0f7d59}
      svg{width:14px;height:14px;fill:#fff}
    </style><button type="button" tabindex="-1" aria-label="Ouvrir Amana" title="Ouvrir Amana">
      <svg viewBox="0 0 16 16"><path d="M8 1.5a4 4 0 0 0-1.6 7.7L5.6 14h4.8l-.8-4.8A4 4 0 0 0 8 1.5z"/></svg></button>`;
    // `mousedown` : le champ garde le focus.
    root.querySelector("button").addEventListener("mousedown", (event) => {
      event.preventDefault();
      if (event.isTrusted) send({ type: "openPopup" });
    });
    document.documentElement.append(holder);
    return holder;
  };

  const place = () => {
    if (!target?.isConnected) return hide();
    const box = target.getBoundingClientRect();
    if (box.width < 90) return hide();
    // Beaucoup de sites mettent leur propre bouton « œil » à droite : on se place à côté, à l'extérieur si l'espace existe.
    const outside = box.right + 32 < innerWidth;
    const el = button();
    el.style.left = `${outside ? box.right + 6 : box.right - 62}px`;
    el.style.top = `${box.top + (box.height - 24) / 2}px`;
    el.style.display = "block";
  };
  const hide = () => { target = undefined; if (holder) holder.style.display = "none"; };

  document.addEventListener("focusin", (event) => {
    const el = event.composedPath()[0];
    if (!(el instanceof HTMLInputElement)) return hide();
    const { user, passwords, code } = amana.find();
    if ([user, code, ...passwords].includes(el)) { target = el; place(); } else hide();
  }, true);
  document.addEventListener("focusout", hide, true);
  addEventListener("scroll", () => target && place(), { capture: true, passive: true });
  addEventListener("resize", () => target && place(), { passive: true });

  // ---- Enregistrement
  let last = "";
  const report = () => {
    const { username, password } = amana.typed();
    // Les connexions en deux pages envoient d'abord l'identifiant seul.
    if (!password) { if (username) send({ type: "username", username }); return; }
    const key = `${username}\n${password}`;
    if (key === last) return;
    last = key;
    send({ type: "capture", username, password });
  };
  // Phase de capture : le code du site n'a pas encore vidé les champs.
  document.addEventListener("submit", report, true);
  document.addEventListener("keydown", (event) => {
    if (event.key === "Enter" && event.composedPath()[0] instanceof HTMLInputElement) report();
  }, true);
  document.addEventListener("click", (event) => {
    const el = event.composedPath().find((node) => node instanceof Element && node.matches("button, input[type=submit], [role=button]"));
    if (!el) return;
    // Un bouton « œil » ou « effacer » n'envoie rien.
    const text = `${el.textContent} ${el.value ?? ""} ${el.getAttribute("aria-label") ?? ""}`;
    if (el.type === "submit" && el.form || /connexion|connecter|continuer|suivant|valider|inscri|créer|enregistrer|log ?in|sign ?(in|up)|next|continue|submit|register/i.test(text)) report();
  }, true);
})();
