// Affiche les propositions d'Amana sous le champ de connexion actif et signale l'envoi d'un mot de passe.
// Ce script voit le nom des comptes du site, jamais les mots de passe : `background.js` les place lui-même dans les champs.
(() => {
  // Après une mise à jour de l'extension, l'ancien script reste dans la page mais ne peut plus parler à personne.
  const send = async (message) => { try { return chrome.runtime?.id ? await chrome.runtime.sendMessage(message) : undefined; } catch { return undefined; } };

  const SEND_WORDS = /connexion|connecter|continuer|suivant|valider|inscri|créer|enregistrer|log ?in|sign ?(in|up)|next|continue|submit|register/i;

  // ---- Éléments affichés. La racine « closed » empêche la page de lire le menu.
  let holder, icon, menu, target, mode, selected = -1, request = 0;
  // Chrome surveille si le menu est vraiment visible : ni couvert, ni transparent, ni déformé.
  let visibleSince = 0;
  // Le remplissage déplace le focus d'un champ à l'autre : le menu ignore ces mouvements.
  let isFilling = false;
  // Le message d'alerte se place au-dessus du champ, pour laisser le bouton d'envoi accessible.
  let isAbove = false;

  const build = () => {
    holder = document.createElement("div");
    holder.popover = "manual";
    holder.style.cssText = "all:initial;position:fixed;inset:auto;margin:0;padding:0;border:0;background:none;overflow:visible;display:none";
    const root = holder.attachShadow({ mode: "closed" });
    root.innerHTML = `<style>
      :host{color-scheme:light dark}
      *{box-sizing:border-box}
      button{all:unset;box-sizing:border-box;cursor:pointer}
      .icon{position:absolute;display:grid;place-items:center;width:24px;height:24px;border-radius:6px;background:#0a6b4c}
      .icon:hover{background:#0f7d59}
      svg{width:14px;height:14px;fill:#fff}
      .menu{position:absolute;width:280px;max-height:236px;overflow-y:auto;padding:5px;border-radius:11px;border:1px solid light-dark(#cfd8d4,#444b51);
        background:light-dark(#fff,#1e2124);color:light-dark(#17201d,#eef2f0);font:13.5px/1.35 system-ui,sans-serif;box-shadow:0 6px 22px rgb(0 0 0/.22)}
      .menu[hidden]{display:none}
      .row{display:block;width:100%;padding:7px 10px;border-radius:7px}
      .row:hover,.row.on{background:light-dark(#dff5ed,#1c3f34)}
      b,span{display:block;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
      b{font-weight:550}
      span,p{color:light-dark(#57635f,#a3aeaa)}
      p{margin:0;padding:7px 10px}
    </style><button class="icon" type="button" tabindex="-1" aria-label="Ouvrir Amana" title="Ouvrir Amana">
      <svg viewBox="0 0 16 16"><path d="M8 1.5a4 4 0 0 0-1.6 7.7L5.6 14h4.8l-.8-4.8A4 4 0 0 0 8 1.5z"/></svg></button>
      <div class="menu" role="listbox" aria-label="Propositions d'Amana" hidden></div>`;
    icon = root.querySelector(".icon");
    menu = root.querySelector(".menu");
    // Le champ garde le focus pendant le clic.
    root.addEventListener("mousedown", (event) => event.preventDefault());
    icon.addEventListener("click", (event) => { if (event.isTrusted) send({ type: "openPopup" }); });
    new IntersectionObserver(([entry]) => { visibleSince = entry.isVisible ? visibleSince || performance.now() : 0; },
      { threshold: [0, 0.5, 0.9, 1], trackVisibility: true, delay: 100 }).observe(menu);
  };

  const place = () => {
    if (!target?.isConnected) return hide();
    const box = target.getBoundingClientRect();
    if (box.width < 90) return hide();
    if (!holder) build();
    // Une boîte de dialogue modale bloque tout ce qui est hors d'elle : on s'y installe.
    const parent = target.closest("dialog:modal") ?? document.documentElement;
    if (holder.parentNode !== parent) parent.append(holder);
    holder.style.display = "block";
    // Couche supérieure de Chrome : aucun `z-index` de la page ne passe devant.
    if (!holder.matches(":popover-open")) holder.showPopover();
    holder.style.left = "0"; holder.style.top = "0";
    // Beaucoup de sites mettent leur propre bouton « œil » à droite : on se place à l'extérieur si l'espace existe.
    icon.style.left = `${box.right + 32 < innerWidth ? box.right + 6 : box.right - 62}px`;
    icon.style.top = `${box.top + (box.height - 24) / 2}px`;
    menu.style.left = `${Math.max(4, Math.min(box.left, innerWidth - 284))}px`;
    const height = menu.offsetHeight, below = box.bottom + 5;
    menu.style.top = `${(below + height > innerHeight || isAbove) && box.top > height + 5 ? box.top - height - 5 : below}px`;
  };

  const closeMenu = () => { request++; isAbove = false; selected = -1; visibleSince = 0; if (menu) { menu.hidden = true; menu.replaceChildren(); } };
  const hide = () => {
    closeMenu();
    target = undefined;
    if (holder) { holder.style.display = "none"; if (holder.isConnected && holder.matches(":popover-open")) holder.hidePopover(); }
  };

  // ---- Propositions
  const row = (title, subtitle, action) => {
    const el = document.createElement("button");
    el.type = "button"; el.tabIndex = -1; el.className = "row"; el.setAttribute("role", "option");
    el.append(Object.assign(document.createElement("b"), { textContent: title }));
    if (subtitle) el.append(Object.assign(document.createElement("span"), { textContent: subtitle }));
    el.addEventListener("click", (event) => { if (event.isTrusted) run(action); });
    el.action = action;
    return el;
  };
  const note = (text, delay = 3000) => { menu.replaceChildren(Object.assign(document.createElement("p"), { textContent: text })); selected = -1; menu.hidden = false; place();
    // Le message peut couvrir le bouton d'envoi : il s'efface seul, sauf si un autre menu l'a remplacé.
    const number = ++request;
    setTimeout(() => { if (number === request) closeMenu(); }, delay);
  };

  /** Une page piégée peut couvrir le menu ou le glisser sous la souris au dernier moment. Il doit être visible depuis 0,4 s. */
  const run = async (action) => {
    if (!visibleSince || performance.now() - visibleSince < 400) return;
    visibleSince = 0;
    const field = target;
    isFilling = true;
    const answer = await send(action);
    isFilling = false;
    if (!field.isConnected) return hide();
    target = field;
    if (action.type === "unlock") return hide();
    if (!answer?.ok) return note(answer?.message ?? "Amana n'a pas pu remplir ce champ. Clique sur le bouton vert.");
    if (action.type === "generate") note("Mot de passe rempli. Amana te proposera de l'enregistrer à l'envoi du formulaire."); else closeMenu();
  };

  const propose = async () => {
    const field = target, number = ++request;
    const answer = await send({ type: "suggest" });
    // Le champ a changé pendant l'attente.
    if (number !== request || field !== target || !holder) return;
    if (answer?.error === "locked") {
      menu.replaceChildren(row("Déverrouiller Amana", "Le coffre est verrouillé", { type: "unlock" }));
    } else if (!answer?.ok) { return; } else if (mode === "new") {
      const limits = amana.find().fresh.map((el) => el.maxLength).filter((n) => n > 0);
      menu.replaceChildren(row("Utiliser un mot de passe solide", "Généré et confirmé par Amana", { type: "generate", limit: limits.length ? Math.min(...limits) : undefined }));
    } else {
      const items = answer.items.filter((item) => mode === "code" ? item.hasCode : item.hasPassword);
      if (!items.length) return;
      menu.replaceChildren(...items.slice(0, 8).map((item) => row(item.title, mode === "code" ? "Remplir le code à usage unique" : item.subtitle, { type: "use", id: item.id, code: mode === "code" })));
    }
    selected = -1;
    menu.hidden = false;
    place();
  };

  const inspect = (event) => {
    const el = event.composedPath()[0];
    if (isFilling) return;
    if (!(el instanceof HTMLInputElement)) return event.type === "focusin" ? hide() : undefined;
    // Un clic dans le champ déjà actif rouvre le menu.
    if (el === target && !menu?.hidden) return;
    const { user, current, fresh, passwords, code } = amana.find();
    if (![user, code, ...passwords].includes(el)) return hide();
    closeMenu();
    target = el;
    mode = el === code ? "code" : fresh.includes(el) ? "new" : el === user && fresh.length && !current ? undefined : "login";
    place();
    // Un champ déjà rempli n'a pas besoin de proposition.
    if (mode && target && !el.value) propose();
  };
  document.addEventListener("focusin", inspect, true);
  document.addEventListener("click", inspect, true);
  document.addEventListener("focusout", () => isFilling || hide(), true);
  document.addEventListener("input", (event) => { if (event.isTrusted) closeMenu(); }, true);
  addEventListener("scroll", () => target && place(), { capture: true, passive: true });
  addEventListener("resize", () => target && place(), { passive: true });

  // Clavier : flèches, Entrée, Échap. Écouté avant la page, pour qu'Entrée n'envoie pas le formulaire.
  addEventListener("keydown", (event) => {
    if (!event.isTrusted || !menu || menu.hidden) return;
    const rows = [...menu.querySelectorAll(".row")];
    if (event.key === "Escape") closeMenu();
    else if ((event.key === "ArrowDown" || event.key === "ArrowUp") && rows.length) {
      selected = (selected + (event.key === "ArrowDown" ? 1 : selected < 0 ? 0 : -1) + rows.length) % rows.length;
      rows.forEach((el, i) => { el.classList.toggle("on", i === selected); el.setAttribute("aria-selected", i === selected); });
      rows[selected].scrollIntoView({ block: "nearest" });
    } else if (event.key === "Enter" && rows[selected]) run(rows[selected].action);
    else return;
    event.preventDefault();
    event.stopImmediatePropagation();
  }, true);

  // ---- Alerte : mot de passe d'un autre site
  // L'app affiche l'alerte dans sa propre fenêtre. Ici, on retient le premier envoi du formulaire.
  let checkTimer, checked = "", suspect, lastRecheck = 0;
  const check = async (field) => {
    const password = field.value;
    if (password.length < 6 || password === checked) return;
    checked = password;
    const answer = await send({ type: "check", password });
    if (field.value === password) suspect = answer?.isMisplaced ? field : undefined;
  };
  document.addEventListener("input", (event) => {
    const el = event.composedPath()[0];
    // Seule une vraie saisie compte : la page ne peut pas tester des mots de passe elle-même.
    if (!event.isTrusted || !(el instanceof HTMLInputElement) || el.type !== "password") return;
    suspect = undefined;
    clearTimeout(checkTimer);
    checkTimer = setTimeout(check, 250, el);
  }, true);
  // L'utilisateur revient de l'alerte vers la page : a-t-il répondu « Je connais ce site » ?
  document.addEventListener("pointermove", async () => {
    if (!suspect || performance.now() - lastRecheck < 700) return;
    lastRecheck = performance.now();
    const field = suspect, answer = await send({ type: "recheck", password: field.value });
    if (answer?.isMisplaced === false && suspect === field) suspect = undefined;
  }, { capture: true, passive: true });

  const isSubmit = (event) => {
    if (event.type === "submit") return true;
    if (event.type === "keydown") return event.key === "Enter" && event.composedPath()[0] instanceof HTMLInputElement;
    const el = event.composedPath().find((node) => node instanceof Element && node.matches("button, input[type=submit], input[type=image], [role=button]"));
    // Un bouton « œil » reste utilisable.
    return !!el && (["submit", "image"].includes(el.type) || SEND_WORDS.test(`${el.textContent} ${el.value ?? ""} ${el.getAttribute("aria-label") ?? ""}`));
  };
  for (const type of ["submit", "click", "keydown"]) {
    addEventListener(type, (event) => {
      if (!suspect?.isConnected || !isSubmit(event)) return;
      event.preventDefault();
      event.stopImmediatePropagation();
      // Un seul blocage : le deuxième envoi passe, l'utilisateur reste maître.
      closeMenu();
      target = suspect;
      suspect = undefined;
      place();
      if (!holder || !target) return;
      isAbove = true;
      note("Envoi retenu par Amana : ce mot de passe est celui d'un autre site. Vérifie l'adresse de la page. Si tu es sûr, envoie de nouveau.", 9000);
    }, true);
  }

  // ---- Remplissage à l'ouverture, pour les accès où l'utilisateur a activé l'option
  if (window.top === window) {
    let asked, timer, mustRetry = false, attempts = 0;
    const autofill = async () => {
      if (document.visibilityState !== "visible") return;
      const field = amana.canAutofill();
      // Une seule demande par champ : si l'utilisateur l'efface, il reste vide.
      // Cinq demandes au plus entre deux retours sur la page : un site qui redessine sans cesse son formulaire ne sollicite pas l'app en boucle.
      if (!field || field === asked || attempts >= 5) return;
      asked = field; attempts++;
      const answer = await send({ type: "autofill" });
      // Coffre verrouillé ou app fermée : on réessaie quand l'utilisateur revient sur la page.
      mustRetry = ["locked", "not_running"].includes(answer?.error);
    };
    // Beaucoup de sites dessinent leur formulaire après le chargement.
    const soon = () => {
      attempts = 0;
      if (mustRetry) { asked = undefined; mustRetry = false; }
      clearTimeout(timer); timer = setTimeout(autofill, 250);
    };
    let isWaiting = false;
    new MutationObserver(() => { if (!isWaiting) { isWaiting = true; setTimeout(() => { isWaiting = false; if (!asked?.isConnected) autofill(); }, 400); } })
      .observe(document.documentElement, { childList: true, subtree: true, attributes: true, attributeFilter: ["style", "class", "hidden", "open"] });
    addEventListener("focus", soon);
    document.addEventListener("visibilitychange", soon);
    soon();
  }

  // ---- Enregistrement
  let last = "";
  const report = () => {
    const { username, password, current } = amana.typed();
    // Les connexions en deux pages envoient d'abord l'identifiant seul.
    if (!password) { if (username) send({ type: "username", username }); return; }
    const key = `${username}\n${password}`;
    if (key === last) return;
    last = key;
    send({ type: "capture", username, password, current });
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
    if (el.type === "submit" && el.form || SEND_WORDS.test(text)) report();
  }, true);
})();
