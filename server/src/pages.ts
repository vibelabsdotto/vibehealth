const escape = (text: string) => text.replace(/[&<>"']/g, (sign) => `&#${sign.charCodeAt(0)};`);

const style = `
:root{color-scheme:light dark;--top:light-dark(#bfc4c8,#14171a);--horizon:light-dark(#d6d9db,#3a4147);--far:light-dark(#c9cdd0,#32383e);--near:light-dark(#aab0b5,#22272b);--ground:light-dark(#f3f4f4,#111416);--text:light-dark(#2b3033,#e6e9ea);--soft:light-dark(#5a6267,#9ba3a8)}
*{box-sizing:border-box;margin:0}body{min-height:100dvh;background:var(--ground);color:var(--text);font:17px/1.5 -apple-system,system-ui,sans-serif}
header{height:min(38dvh,300px);background:linear-gradient(var(--top),var(--horizon));position:relative;overflow:hidden}
header svg{position:absolute;inset:auto 0 -1px;width:100%;height:70%}
main{max-width:26rem;margin:0 auto;padding:1.25rem 1.5rem 3rem}
h1{font-size:1.75rem;line-height:1.2;letter-spacing:-.01em;margin-bottom:.6rem;text-wrap:balance}p{color:var(--soft);margin-bottom:1rem;text-wrap:pretty}
strong{color:var(--text);font-weight:600}label{display:block;font-weight:600;margin:1.5rem 0 .4rem}
input{width:100%;height:60px;padding:0 1rem;border:1.5px solid var(--soft);border-radius:14px;background:transparent;color:inherit;font:600 1.6rem/1 ui-monospace,monospace;letter-spacing:.14em;text-align:center;text-transform:uppercase}
input:focus{outline:3px solid var(--text);outline-offset:2px}button{width:100%;height:54px;margin-top:1rem;border:0;border-radius:27px;background:var(--text);color:var(--ground);font:600 1.05rem/1 inherit;font-family:inherit;cursor:pointer}
button:active{opacity:.8}a{color:inherit}.problem{color:light-dark(#a3261b,#ff9d92);font-weight:500}`;

const landscape = `<svg viewBox="0 0 400 200" preserveAspectRatio="none" aria-hidden="true"><path fill="var(--far)" d="M0 90C40 70 70 96 110 84S180 40 220 62s60 40 100 22 60-14 80-4v136H0Z"/><path fill="var(--near)" d="M0 140c50-26 80 4 130-8s70-44 110-22 90 34 160 10v90H0Z"/><path fill="var(--ground)" d="M0 172c60-8 110-6 150-16s70-52 104-50 40 58 74 62 50-2 72-2v44H0Z"/></svg>`;

const page = (title: string, content: string) => `<!doctype html><html lang="de"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="robots" content="noindex"><title>${escape(title)}</title><style>${style}</style></head><body><header>${landscape}</header><main>${content}</main></body></html>`;

export const homePage = () => page("VibeHealth", `<h1>Hier wohnt der Server von VibeHealth.</h1>
<p>Er hält eine Kopie der Daten aus der iPhone-App und zeigt sie nur Programmen, die ihr Besitzer selbst verbunden hat.</p>
<p>App, Server und Anleitung sind offen: <a href="https://github.com/vibelabsdotto/vibehealth">vibelabsdotto/vibehealth</a></p>`);

export const authorizePage = (client: string, target: string, fields: Record<string, string>, problem?: string) => page("Zugriff erlauben", `<h1>${escape(client)} möchte deine Gesundheitsdaten lesen.</h1>
<p>Tage, Schlaf, Puls und, falls eingeschaltet, Stimmung mit Notizen. Ändern oder löschen geht damit nicht. Danach geht es zurück zu <strong>${escape(target)}</strong>.</p>
<form method="post" action="/authorize">${Object.entries(fields).map(([name, value]) => `<input type="hidden" name="${escape(name)}" value="${escape(value)}">`).join("")}
<label for="code">Code aus der App</label><input id="code" name="code" autocomplete="one-time-code" autocapitalize="characters" spellcheck="false" maxlength="9" placeholder="ABCD-EFGH" required autofocus>
${problem ? `<p class="problem" role="alert" style="margin-top:.75rem">${escape(problem)}</p>` : ""}<button>Zugriff erlauben</button></form>
<p style="margin-top:1.25rem">Den Code zeigt die App unter Einstellungen, „Mit deiner KI verbinden“. Du kennst ${escape(client)} nicht? Dann schließ diese Seite.</p>`);

export const problemPage = (text: string) => page("Das hat nicht geklappt", `<h1>Das hat nicht geklappt.</h1><p>${escape(text)}</p>`);
