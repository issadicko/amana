// Fait le lien entre les pages et l'app. Aucun mot de passe n'est stocké ici.
const HOST = "app.amana.host";
const TEN_MINUTES = 600_000;

chrome.runtime.onMessage.addListener((message, sender) => {
  // Seuls nos scripts de page passent par ici. Le menu parle directement à l'app.
  if (sender.id !== chrome.runtime.id || !sender.tab) return;
  if (message.type === "openPopup") chrome.action.openPopup({ windowId: sender.tab.windowId }).catch(() => {});
  if (message.type === "username") remember(sender, message.username);
  if (message.type === "capture") capture(sender, message);
});

// L'adresse vient de Chrome (`sender.origin`), jamais de la page.
const isSite = (origin) => /^https?:\/\//.test(origin ?? "");

async function remember(sender, username) {
  if (isSite(sender.origin)) await chrome.storage.session.set({ [`user-${sender.tab.id}`]: { origin: sender.origin, username, time: Date.now() } });
}

async function capture(sender, { username, password }) {
  if (!isSite(sender.origin)) return;
  if (!username) {
    const key = `user-${sender.tab.id}`, saved = (await chrome.storage.session.get(key))[key];
    if (saved?.origin === sender.origin && Date.now() - saved.time < TEN_MINUTES) username = saved.username;
  }
  // L'app fermée ou verrouillée ignore la demande : rien à montrer à l'utilisateur.
  chrome.runtime.sendNativeMessage(HOST, { type: "capture", url: sender.origin, username, password }).catch(() => {});
}

chrome.tabs.onRemoved.addListener((id) => chrome.storage.session.remove(`user-${id}`));
