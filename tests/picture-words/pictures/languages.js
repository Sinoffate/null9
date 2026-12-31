// Draws two pictures for each of a few languages, light and dark. Usage: node languages.js <folder>
const fs = require("fs");
const path = require("path");
const { chromium } = require("playwright");
const lines = {
  deu: "Während des Spiels stürzte der Server plötzlich ab|Könntest du später die Lösung für das größte Rätsel erklären|Wir müssen übermorgen früher aufhören|Verbindung unterbrochen, bitte überprüfen Sie das Gerät",
  fra: "Le serveur a été arrêté à cause d'une mise à jour forcée|Quelqu'un a trouvé la clé derrière le château|Très bonne soirée, à bientôt peut-être|Problème détecté pendant l'opération, réessayez",
  rus: "Сервер внезапно перестал отвечать после обновления|Кто хочет сыграть сегодня вечером|Ошибка подключения, проверьте настройки сети|Спасибо большое, теперь всё работает",
  jpn: "サーバーに接続できませんでした|今夜みんなでゲームをしませんか|設定を確認してから再起動してください|新しい武器を手に入れました",
};
(async () => {
  const out = path.resolve(process.argv[2]), wanted = [];
  fs.mkdirSync(out, { recursive: true });
  const browser = await chromium.launch();
  for (const [language, text] of Object.entries(lines)) for (const dark of [false, true]) {
    const page = await browser.newPage({ viewport: { width: 900, height: 420 } });
    const all = text.split("|");
    await page.setContent(`<meta charset=utf-8><body lang="${language === "jpn" ? "ja" : ""}" style="font:${dark ? 16 : 20}px/1.9 'DejaVu Sans','IPAPGothic';padding:20px;${dark ? "background:#1c1f26;color:#e6e8ee" : ""}">${all.map((l) => `<div>${l}</div>`).join("")}`);
    const file = `${language}-${dark ? "dark" : "light"}.png`;
    await page.screenshot({ path: path.join(out, file) });
    const words = language === "jpn" ? all : [...new Set(text.split(/[^\p{L}]+/u).filter((w) => w.length > 3))];
    wanted.push({ file, kind: language, layout: "", font: "", size: 0, words });
  }
  await browser.close();
  fs.writeFileSync(path.join(out, "words.json"), JSON.stringify(wanted, null, 1) + "\n");
})();
