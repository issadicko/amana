// Fait le lien entre les pages et l'app. Aucun mot de passe n'est stocké ici.
const HOST = "app.amana.host";
const TEN_MINUTES = 600_000;

chrome.runtime.onMessage.addListener((message, sender, reply) => {
  // Seuls nos scripts de page passent par ici. Le menu parle directement à l'app.
  if (sender.id !== chrome.runtime.id || !sender.tab) return;
  if (message.type === "openPopup") chrome.action.openPopup({ windowId: sender.tab.windowId }).catch(() => {});
  if (message.type === "username") remember(sender, message.username);
  if (message.type === "capture") capture(sender, message);
  if (["suggest", "use", "generate", "unlock", "autofill", "check", "recheck"].includes(message.type)) {
    propose(sender, message).then(reply, () => reply({ ok: false }));
    return true;
  }
});

const native = (message) => chrome.runtime.sendNativeMessage(HOST, message);

/** Répond au menu affiché sous un champ. La page n'obtient que des noms de comptes : les secrets passent d'ici au champ. */
async function propose(sender, { type, id, code, limit, password }) {
  if (!isSite(sender.origin)) return { ok: false };
  if (type === "unlock") return native({ type });
  // La page apprend seulement s'il faut retenir l'envoi, pas le nom du compte.
  if (type === "check" || type === "recheck") return { ok: true, isMisplaced: (await native({ type, url: sender.origin, password })).isMisplaced === true };
  if (type === "suggest") {
    const { ok, error, items = [] } = await native({ type, url: sender.origin });
    return { ok, error, items: items.map(({ id, title, subtitle, hasPassword, hasCode }) => ({ id, title, subtitle, hasPassword, hasCode })) };
  }
  // Sans clic : seulement la page principale, et pas une page préchargée que l'utilisateur ne voit pas.
  if (type === "autofill" && (sender.frameId !== 0 || sender.documentLifecycle !== "active")) return { ok: false };
  const answer = await native(type === "autofill" ? { type, url: sender.origin } : type === "generate" ? { type, url: sender.origin, limit } : { type: code ? "code" : "credentials", id, url: sender.origin });
  if (!answer.ok) return { ok: false, error: answer.error, message: answer.message };
  const values = { origin: sender.origin, username: answer.username, password: answer.password, code: answer.code, isNew: type === "generate", isQuiet: type === "autofill" };
  // `documentId` vise le document qui a fait la demande : si la page a changé, Chrome refuse.
  const [{ result }] = await chrome.scripting.executeScript({
    target: { tabId: sender.tab.id, documentIds: [sender.documentId] },
    func: (data) => amana.fill(data),
    args: [Object.fromEntries(Object.entries(values).filter(([, value]) => value !== undefined))],
  });
  return { ok: !!result };
}

// L'adresse vient de Chrome (`sender.origin`), jamais de la page.
const isSite = (origin) => /^https?:\/\//.test(origin ?? "");

async function remember(sender, username) {
  if (isSite(sender.origin)) await chrome.storage.session.set({ [`user-${sender.tab.id}`]: { origin: sender.origin, username, time: Date.now() } });
}

async function capture(sender, { username, password, current }) {
  if (!isSite(sender.origin)) return;
  if (!username) {
    const key = `user-${sender.tab.id}`, saved = (await chrome.storage.session.get(key))[key];
    if (saved?.origin === sender.origin && Date.now() - saved.time < TEN_MINUTES) username = saved.username;
  }
  // L'app fermée ou verrouillée ignore la demande : rien à montrer à l'utilisateur.
  chrome.runtime.sendNativeMessage(HOST, { type: "capture", url: sender.origin, username, password, current }).catch(() => {});
}

chrome.tabs.onRemoved.addListener((id) => chrome.storage.session.remove(`user-${id}`));
