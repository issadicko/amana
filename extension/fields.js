// Trouve et remplit les champs de connexion. Ce fichier tourne dans le monde isolé de l'extension :
// la page ne voit pas `amana` et ne peut pas le remplacer.
globalThis.amana ??= (() => {
  const visible = (el) => {
    if (el.disabled || el.readOnly) return false;
    const box = el.getBoundingClientRect(), style = getComputedStyle(el);
    return box.width > 20 && box.height > 8 && style.visibility !== "hidden" && Number(style.opacity) > 0.1;
  };

  // Les composants web cachent leurs champs dans des racines « shadow ».
  const inputs = (root = document) => {
    const found = [...root.querySelectorAll("input")];
    for (const el of root.querySelectorAll("*")) if (el.shadowRoot) found.push(...inputs(el.shadowRoot));
    return found;
  };

  const hint = (el) => `${el.autocomplete} ${el.name} ${el.id} ${el.placeholder} ${el.getAttribute("aria-label") ?? ""}`.toLowerCase();
  const isText = (el) => ["text", "email", "tel", ""].includes(el.type);
  const isCode = (el) => ["text", "tel", "number", "password"].includes(el.type) && /one-time-code|otp|totp|2fa|mfa|verification.?code|code.?(de.?)?(vérif|verif|sécur|secur)/.test(hint(el));
  const isUser = (el) => isText(el) && !isCode(el) && /user|email|e-mail|login|identifi|account|compte|webauthn|courriel/.test(hint(el));

  const find = () => {
    const all = inputs().filter(visible);
    const code = all.find(isCode);
    const passwords = all.filter((el) => el.type === "password" && el !== code);
    const fresh = passwords.filter((el) => el.autocomplete === "new-password" || (passwords.length > 1 && el.autocomplete !== "current-password" && el !== passwords[0]));
    const current = passwords.find((el) => !fresh.includes(el));
    const anchor = current ?? passwords[0];
    let user;
    if (anchor) {
      // L'identifiant est le dernier champ texte avant le mot de passe, dans le même formulaire.
      const before = all.slice(0, all.indexOf(anchor)).filter((el) => isText(el) && el !== code && el.form === anchor.form);
      user = before.findLast(isUser) ?? before.at(-1);
    } else {
      user = all.find((el) => isUser(el) && !/search|newsletter|recherche/.test(hint(el) + (el.form?.action ?? "")));
    }
    return { user, current, fresh, passwords, code };
  };

  // Passe par le setter natif : React et Vue ignorent une simple affectation de `value`.
  const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value").set;
  const type = (el, value) => {
    el.focus();
    setter.call(el, value);
    el.dispatchEvent(new InputEvent("input", { bubbles: true, composed: true, inputType: "insertText", data: value }));
    el.dispatchEvent(new Event("change", { bubbles: true }));
  };

  return {
    find,
    probe() {
      const { user, current, passwords, code } = find();
      return { origin: location.origin, user: !!user, password: passwords.length > 0, login: !!(current ?? user), code: !!code };
    },
    // `origin` est relu ici : la page a pu changer depuis la demande.
    fill({ origin, username, password, code, isNew }) {
      if (location.origin !== origin) return false;
      const fields = find();
      if (code) { if (fields.code) type(fields.code, code); return !!fields.code; }
      if (fields.user && username) type(fields.user, username);
      const targets = isNew ? (fields.fresh.length ? fields.fresh : fields.passwords) : fields.current ? [fields.current] : fields.passwords.slice(0, 1);
      if (password) for (const el of targets) type(el, password);
      return !!(fields.user || targets.length);
    },
    // Ce que l'utilisateur vient de taper, au moment de l'envoi.
    typed() {
      const { user, current, fresh } = find();
      return { username: user?.value.trim() ?? "", password: fresh.at(-1)?.value || current?.value || "" };
    },
  };
})();
