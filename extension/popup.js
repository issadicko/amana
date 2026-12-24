const HOST = "app.amana.host";
const $ = (id) => document.getElementById(id);

const ICONS = {
  username: ["Copier l'identifiant", '<circle cx="8" cy="5" r="2.75"/><path d="M2.75 14c.4-3 2.5-4.5 5.25-4.5s4.85 1.5 5.25 4.5"/>'],
  password: ["Copier le mot de passe", '<circle cx="5" cy="11" r="2.75"/><path d="M7 9l6.5-6.5M11 5l2 2"/>'],
  code: ["Copier le code à usage unique", '<circle cx="8" cy="8" r="6"/><path d="M8 4.5V8l2.25 1.5"/>'],
};

/** Pages de l'onglet : le document principal et ses cadres, avec les champs trouvés dans chacun. */
let frames = [];
let tab;
let shown = [];
let siteItems = [];
let poll;

async function ask(type, details = {}) {
  try {
    return await chrome.runtime.sendNativeMessage(HOST, { type, ...details });
  } catch (error) {
    // Chrome ne donne pas de code d'erreur, seulement un texte en anglais.
    const isMissing = /not found|forbidden/i.test(error.message);
    return { ok: false, error: isMissing ? "no_host" : "failed", message: error.message };
  }
}

function say(text, isBad = false) {
  $("status").textContent = text;
  $("status").classList.toggle("bad", isBad);
  $("status").hidden = false;
}

function show(id) {
  for (const name of ["gate", "vault", "create"]) $(name).hidden = name !== id;
}

const GATES = {
  no_host: ["Relie ce navigateur", "Ouvre l'app Amana sur ce Mac, puis va dans Réglages > Navigateurs et active ce navigateur.", null],
  not_running: ["L'app est fermée", "Ton coffre reste dans l'app Amana. Ouvre-la pour continuer.", ["Ouvrir l'app", "launch"]],
  missing: ["Crée ton coffre", "L'app attend ton mot de passe maître.", ["Ouvrir l'app", "unlock"]],
  locked: ["Coffre verrouillé", "Déverrouille-le dans l'app, puis reviens ici.", ["Déverrouiller", "unlock"]],
  approval: ["Autorise ce navigateur", "Réponds à la demande affichée par l'app.", ["Ouvrir l'app", "unlock"]],
};

function gate({ error, message }) {
  const [title, text, action] = GATES[error] ?? ["Connexion impossible", message ?? "L'app n'a pas répondu.", null];
  $("gate-title").textContent = title;
  $("gate-text").textContent = text;
  $("gate-action").hidden = !action;
  if (action) {
    $("gate-action").textContent = action[0];
    $("gate-action").onclick = () => ask(action[1]);
  }
  show("gate");
  // Le menu se met à jour seul dès que l'app répond.
  poll ??= setInterval(async () => {
    const answer = await ask("poll");
    if (answer.ok) { clearInterval(poll); poll = undefined; start(); } else if (answer.error !== error) { clearInterval(poll); poll = undefined; gate(answer); }
  }, 900);
}

async function readPage() {
  // `?tab=` sert aux essais : le menu s'ouvre alors dans un onglet ordinaire.
  const forced = Number(new URLSearchParams(location.search).get("tab"));
  tab = forced ? await chrome.tabs.get(forced) : (await chrome.tabs.query({ active: true, currentWindow: true }))[0];
  frames = [];
  if (!tab || !/^https?:/.test(tab.url ?? "")) return;
  const target = { tabId: tab.id, allFrames: true };
  try {
    await chrome.scripting.executeScript({ target, files: ["fields.js"] });
    const results = await chrome.scripting.executeScript({ target, func: () => amana.probe() });
    frames = results.filter(({ result }) => /^https?:/.test(result?.origin ?? "")).map(({ documentId, frameId, result }) => ({ documentId, frameId, ...result }))
      .sort((a, b) => a.frameId - b.frameId);
  } catch { /* Chrome interdit cette page aux extensions (Web Store, par exemple). */ }
}

const topOrigin = () => /^https?:/.test(tab?.url ?? "") ? new URL(tab.url).origin : undefined;

async function start() {
  const status = await ask("status");
  if (!status.ok) return gate(status);
  await readPage();
  // Un site peut placer sa connexion dans un cadre d'une autre adresse. On garde l'adresse qui a donné chaque accès.
  const origins = [...new Set([topOrigin(), ...frames.filter((f) => f.login || f.code).map((f) => f.origin)])].filter(Boolean).slice(0, 5);
  siteItems = [];
  for (const origin of origins) {
    const { items = [] } = await ask("matches", { url: origin });
    for (const item of items) {
      const known = siteItems.find((other) => other.id === item.id);
      if (known) known.origins.push(origin); else siteItems.push({ ...item, origins: [origin] });
    }
  }
  $("status").hidden = true;
  show("vault");
  render(siteItems);
  $("new").hidden = !topOrigin();
  $("search").focus();
}

function render(items) {
  const query = $("search").value.trim();
  shown = items;
  $("heading").textContent = query ? "Tous les accès" : topOrigin() ? `Pour ${new URL(tab.url).host}` : "Cette page n'accepte pas de mot de passe";
  $("empty").hidden = items.length > 0;
  $("empty").textContent = query ? `Aucun accès ne contient « ${query} ».` : "Aucun accès enregistré pour ce site. Cherche dans le coffre ou crée un accès.";
  $("list").replaceChildren(...items.map(row));
}

function row(item, index) {
  const li = document.createElement("li");
  li.classList.toggle("first", index === 0);
  const fill = document.createElement("button");
  fill.className = "fill";
  // `textContent` partout : un titre d'accès ne peut pas injecter de HTML.
  const title = Object.assign(document.createElement("span"), { className: "title" });
  title.append(Object.assign(document.createElement("span"), { textContent: item.title }));
  if (item.environment) title.append(Object.assign(document.createElement("span"), { className: `badge ${item.environment}`, textContent: item.environment }));
  fill.append(title, Object.assign(document.createElement("span"), { className: "subtitle", textContent: item.subtitle }));
  fill.title = destination(item) ? "Remplir la page" : item.hasPassword ? "Copier le mot de passe" : "Ouvrir dans l'app";
  fill.onclick = () => activate(item);
  li.append(fill);
  for (const field of ["username", "password", "code"]) {
    if (field === "password" && !item.hasPassword || field === "code" && !item.hasCode || field === "username" && item.kind === "note") continue;
    const [label, path] = ICONS[field], button = document.createElement("button");
    button.className = "icon";
    button.title = label;
    button.setAttribute("aria-label", `${label} : ${item.title}`);
    button.innerHTML = `<svg viewBox="0 0 16 16" aria-hidden="true">${path}</svg>`;
    button.onclick = () => copy(item, field);
    li.append(button);
  }
  return li;
}

/** Cadre où cet accès peut être rempli. L'app vérifie l'adresse une seconde fois. */
function destination(item) {
  const origins = siteItems.find((other) => other.id === item.id)?.origins ?? [];
  return frames.find((f) => origins.includes(f.origin) && (f.login || f.password || f.code && item.hasCode));
}

async function copy(item, field) {
  const answer = await ask("copy", { id: item.id, field });
  if (!answer.ok) return GATES[answer.error] ? gate(answer) : say(answer.message, true);
  say({ username: "Identifiant copié", password: "Mot de passe copié", code: "Code copié" }[field]);
}

async function activate(item) {
  const frame = destination(item);
  if (!frame) return item.hasPassword ? copy(item, "password") : ask("open", { id: item.id });
  const wantsCode = frame.code && item.hasCode && !frame.password;
  const answer = await ask(wantsCode ? "code" : "credentials", { id: item.id, url: frame.origin });
  if (!answer.ok) return GATES[answer.error] ? gate(answer) : say(answer.message, true);
  await fill(frame, { username: answer.username, password: answer.password, code: answer.code });
}

/** Vise le document exact : si la page a changé entre-temps, Chrome refuse et rien n'est rempli. */
async function fill(frame, values) {
  try {
    const [{ result }] = await chrome.scripting.executeScript({
      target: { tabId: tab.id, documentIds: [frame.documentId] },
      func: (data) => amana.fill(data),
      args: [Object.fromEntries(Object.entries({ origin: frame.origin, ...values }).filter(([, value]) => value !== undefined))],
    });
    if (!result) return say("Le formulaire a changé. Rouvre ce menu et réessaie.", true);
    say("Rempli");
    if (!new URLSearchParams(location.search).has("tab")) window.close();
  } catch {
    say("La page a changé. Rouvre ce menu et réessaie.", true);
  }
}

// ---- Recherche

let searchNumber = 0;
$("search").addEventListener("input", async () => {
  const number = ++searchNumber, query = $("search").value.trim();
  if (!query) return render(siteItems);
  const answer = await ask("search", { query });
  // Une réponse lente ne remplace pas une recherche plus récente.
  if (number !== searchNumber) return;
  if (answer.ok) render(answer.items); else gate(answer);
});
$("search").addEventListener("keydown", (event) => { if (event.key === "Enter" && shown[0]) activate(shown[0]); });

// ---- Nouvel accès

$("new").onclick = async () => {
  $("create-site").textContent = topOrigin();
  $("create-title").value = new URL(tab.url).host.replace(/^www\./, "");
  $("create-user").value = "";
  $("create-password").value = (await ask("generate")).password ?? "";
  $("status").hidden = true;
  show("create");
  $("create-user").focus();
};
$("again").onclick = async () => { $("create-password").value = (await ask("generate")).password ?? ""; };
$("cancel").onclick = () => show("vault");
$("create").addEventListener("submit", async (event) => {
  event.preventDefault();
  const values = { username: $("create-user").value.trim(), password: $("create-password").value };
  const answer = await ask("create", { url: topOrigin(), title: $("create-title").value, ...values });
  if (!answer.ok) return GATES[answer.error] ? gate(answer) : say(answer.message, true);
  const frame = frames.find((f) => f.origin === topOrigin() && f.password);
  if (frame) return fill(frame, { ...values, isNew: true });
  await start();
  say("Accès enregistré");
});

$("open").onclick = () => ask("open");
$("lock").onclick = async () => { await ask("lock"); gate({ error: "locked" }); };

start();
