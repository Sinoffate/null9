// Draws the pictures for the trial, and writes down which ten words to look for in each.
// Everything in them is made up. Usage: node draw.js <seed> <folder>
const fs = require("fs");
const path = require("path");
const { chromium } = require("playwright");

const seed = Number(process.argv[2]);
const out = path.resolve(process.argv[3]);
let state = seed >>> 0;
const random = () => {
  state = (state + 0x6d2b79f5) >>> 0;
  let t = Math.imul(state ^ (state >>> 15), 1 | state);
  t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
  return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
};
const int = (a, b) => a + Math.floor(random() * (b - a + 1));
const pick = (list) => list[int(0, list.length - 1)];
const some = (list, n) => {
  const rest = [...list];
  return Array.from({ length: Math.min(n, rest.length) }, () => rest.splice(int(0, rest.length - 1), 1)[0]);
};
const range = (n, make) => Array.from({ length: n }, (_, i) => make(i));
const hex = (n) => range(n, () => pick([..."0123456789abcdef"])).join("");
const safe = (s) => String(s).replace(/&/g, "&amp;").replace(/</g, "&lt;");
const title = (s) => s[0].toUpperCase() + s.slice(1);
const list = (s) => s.trim().split(/\s+/);

const names = list(`Marlow Pixie Torben Quill Sable Juniper Onyx Fennel Bramble Rook Isolde Wren Kestrel Mossy
  Gadget Tundra Velvet Zephyr Nimbus Hazel Copper Lynx Dorian Saffron Birch Echo Maple Orion Thistle Cobalt`);
const places = list(`Ashfall Frosthollow Ironkeep Duskwater Emberforge Stormreach Greyhaven Thornwood Saltmarsh
  Highgarrison Moonspire Blackmere Coldharbor Wyrmrest Sunscar Mistvale Ravenford Deepdelve Goldcrest Oakenshire`);
const things = list(`sword shield potion armor helmet lantern bow dagger hammer amulet cloak gauntlet crystal scroll
  arrow torch rope compass blueprint feather ingot leather pickaxe crossbow talisman satchel spear bandage`);
const kinds = list(`Ancient Burning Frozen Cursed Sacred Rusted Polished Shattered Enchanted Hollow Savage Silent
  Crimson Emerald Spectral Broken Heavy Swift Royal Forgotten`);
const verbs = list(`Collect Defend Escort Destroy Discover Repair Deliver Capture Investigate Explore Gather Rescue`);
const parts = list(`database session network renderer texture shader audio input storage scheduler cache config
  plugin module socket thread worker request server client physics inventory launcher updater decoder profile`);
const errors = list(`NullReferenceException TimeoutError ConnectionRefused IndexOutOfRange AccessViolation OutOfMemory
  FileNotFound PermissionDenied SegmentationFault StackOverflow InvalidOperation DeviceRemoved ChecksumMismatch`);
const did = list(`failed started stopped loaded skipped finished retrying waiting opened closed updated rejected
  dropped restored connected created removed scheduled compiled`);
const talk = `did anyone else get that error after the patch yesterday
the server keeps crashing whenever somebody opens the big chest
are we still playing tomorrow evening or should we move it
my headset died again so only typing tonight sorry
found a shortcut behind the waterfall near the second bridge
that boss fight took us almost three hours yesterday
can somebody send me the password for the modded world
just turn off the overlay and restart the launcher
pizza arrives in twenty minutes then I'm ready
the new graphics driver fixed the stuttering for me
who wants to join the ranked match around eight
I uploaded the screenshots from last weekend to the wall
nobody told me we needed potions for this dungeon
remember to vote before Friday otherwise we pick randomly
my brother accidentally deleted the whole savegame folder
that was the funniest round we ever played honestly
please check whether the backup actually finished
works perfectly now thanks for explaining everything
we should build the farm closer to the village next time
the update removed my favorite weapon completely
try verifying the game files first that helped before
somebody left the microphone open while eating chips
the tournament bracket looks brutal this month
let me finish dinner and then we can start the raid
I ordered another keyboard because the spacebar broke`.split("\n");

const fonts = {
  plain: ["Roboto", "Open Sans", "Noto Sans", "Inter", "Atkinson Hyperlegible Next", "Liberation Sans"],
  mono: ["Fira Code", "Ubuntu Mono", "Cascadia Code", "DejaVu Sans Mono", "Atkinson Hyperlegible Mono", "Liberation Mono"],
  game: ["Rajdhani", "Exo 2", "Bebas Neue", "Cinzel", "Oswald", "Josefin Sans", "Roboto", "Noto Sans"],
  pixel: ["VT323", "Pixelify Sans"],
};
const t = (text, style = "") => `<span class="t" style="${style}">${safe(text)}</span>`;
const line = (text, style = "") => `<div class="t" style="${style}">${safe(text)}</div>`;

// ---- Games: writing over a busy scene, the way games do it.
const scene = (w, h) => {
  const hue = int(0, 359), light = int(12, 60), shapes = [];
  for (let layer = 0; layer < 5; layer++) {
    let y = h * (0.3 + layer * 0.14), points = [`0,${h}`];
    for (let x = 0; x <= w; x += w / 24) points.push(`${x},${(y += (random() - 0.5) * h * 0.09)}`);
    points.push(`${w},${h}`);
    shapes.push(`<polygon points="${points.join(" ")}" fill="hsl(${hue + layer * 14},${int(15, 55)}%,${Math.max(6, light - layer * 8)}%)"/>`);
  }
  for (let i = 0; i < 90; i++) {
    const x = int(0, w), y = int(0, h), s = int(8, 130), c = `hsla(${hue + int(-50, 50)},${int(10, 70)}%,${int(8, 80)}%,${random().toFixed(2)})`;
    shapes.push(pick([
      `<circle cx="${x}" cy="${y}" r="${s / 2}" fill="${c}"/>`,
      `<rect x="${x}" y="${y}" width="${s}" height="${s * 1.6}" fill="${c}" transform="rotate(${int(0, 90)} ${x} ${y})"/>`,
      `<polygon points="${x},${y} ${x + s},${y + s * 1.8} ${x - s},${y + s * 1.8}" fill="${c}"/>`,
    ]));
  }
  return `<svg width="${w}" height="${h}" style="position:absolute;inset:0"><defs>
    <linearGradient id="sky" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="hsl(${hue + 150},45%,${light}%)"/><stop offset="1" stop-color="hsl(${hue + 200},55%,${light + 28}%)"/></linearGradient>
    <filter id="noise"><feTurbulence type="fractalNoise" baseFrequency="${(0.01 + random() * 0.05).toFixed(3)}" numOctaves="4" seed="${int(1, 999)}"/><feColorMatrix values="0 0 0 0 .5  0 0 0 0 .5  0 0 0 0 .45  .9 .5 0 0 -.4"/></filter></defs>
    <rect width="100%" height="100%" fill="url(#sky)"/>${shapes.join("")}<rect width="100%" height="100%" filter="url(#noise)" opacity="${(0.2 + random() * 0.4).toFixed(2)}"/></svg>`;
};
const edge = () => pick(["text-shadow:0 1px 3px #000,0 0 5px #000", "text-shadow:1px 1px 0 #000,-1px -1px 0 #000,1px -1px 0 #000,-1px 1px 0 #000", "text-shadow:0 2px 4px rgba(0,0,0,.7)", ""]);
const at = (place, html, style = "") => `<div style="position:absolute;${place};${style}">${html}</div>`;
const panel = () => `background:rgba(${pick(["10,14,22", "30,20,10", "0,0,0", "20,30,24"])},${(0.45 + random() * 0.5).toFixed(2)});padding:16px 20px;border:1px solid rgba(255,255,255,.2)`;
const item = () => `${pick(kinds)} ${title(pick(things))}`;
const color = () => pick(["#fff", "#f2e6c4", "#ffd34d", "#7fe07f", "#8fd0ff", "#ff8a7a", "#e3a4ff"]);

const games = {
  quests: () => at("right:40px;top:120px;width:420px", line(`${title(pick(verbs))} the ruins of ${pick(places)}`, "font-size:1.35em;color:#ffd34d") +
    range(6, () => line(`${pick(verbs)} ${int(3, 30)} ${pick(things)}s near ${pick(places)}`, `margin:6px 0;color:${color()}`)).join("")) +
    at("left:36px;top:30px", line(`${pick(places)} Outskirts`, "font-size:1.6em") + line(`Level ${int(5, 70)} ${pick(["Warrior", "Ranger", "Sorcerer", "Engineer", "Healer"])}`)) +
    at("left:36px;bottom:40px;width:560px", range(7, () => line(`[${pick(["Party", "Guild", "General", "Trade"])}] ${pick(names)}: ${pick(talk).split(" ").slice(0, 8).join(" ")}`, `font-size:.85em;color:${color()}`)).join("")),
  scores: () => at("left:12%;top:12%;right:12%", line(`${pick(places)} - ${pick(["Domination", "Capture the Flag", "Team Deathmatch", "Escort"])}`, "font-size:1.8em;margin-bottom:10px") +
    `<table style="width:100%;border-spacing:0 5px">` + `<tr>${["Player", "Score", "Kills", "Deaths", "Assists", "Ping"].map((x) => `<td>${t(x, "opacity:.75")}</td>`).join("")}</tr>` +
    some(names, 12).map((n) => `<tr>${[n + int(10, 99), int(1000, 9999), int(0, 40), int(0, 30), int(0, 20), int(9, 180)].map((x) => `<td>${t(x)}</td>`).join("")}</tr>`).join("") + "</table>", panel()),
  bag: () => at("left:10%;top:16%;width:36%", line("Inventory", "font-size:1.7em") + range(12, () => line(`${item()} x${int(1, 64)}`, `margin:5px 0;color:${color()}`)).join(""), panel()) +
    at("right:10%;top:22%;width:32%", line(item(), "font-size:1.4em;color:#e3a4ff") + line(pick(["Legendary two-handed weapon", "Epic light armor", "Rare trinket", "Common ingredient"])) +
      range(4, () => line(`+${int(5, 90)} ${pick(["Strength", "Agility", "Intellect", "Stamina", "Critical chance", "Fire resistance", "Attack speed"])}`, "color:#7fe07f")).join("") +
      line(`Forged in ${pick(places)} for ${pick(names)}, who never returned.`, "font-style:italic;color:#ffd34d;margin-top:8px") + line(`Requires level ${int(10, 70)}`), panel()),
  menu: () => at("left:8%;top:10%;width:46%", line("Graphics settings", "font-size:1.8em;margin-bottom:12px") +
    some(["Texture quality", "Shadow distance", "Anti-aliasing", "Vertical sync", "Field of view", "Motion blur", "Ambient occlusion", "Render scale", "Anisotropic filtering", "Reflections", "Window mode", "Frame limit"], 9)
      .map((x) => `<div style="display:flex;justify-content:space-between;margin:9px 0">${t(x)}${t(pick(["Ultra", "Medium", "Disabled", "Enabled", "Borderless", "Automatic", int(60, 240)]), `color:${color()}`)}</div>`).join(""), panel()) +
    at("right:8%;bottom:10%;width:26%", line("Changes need a restart of the game before they apply.") + line("Press Escape to discard"), panel()),
  lost: () => at("left:28%;top:32%;width:44%;text-align:center", line(pick(["Connection lost", "Disconnected from server", "Unable to join lobby", "Matchmaking failed"]), "font-size:1.8em") +
    line(`${pick(["The host has closed the session", "Your client version is outdated", "Authentication servers are unavailable", "You were removed for inactivity"])}.`, "margin:12px") +
    line(`Error code: ${pick(["NET", "AUTH", "LOBBY", "SYNC"])}${int(1000, 9999)} ${hex(8).toUpperCase()}`, "margin:8px") + line(`Reconnecting to ${pick(places)} in ${int(5, 59)} seconds`) + line("Return to main menu", "margin-top:16px;font-size:1.2em"), panel()) +
    at("left:30px;bottom:24px", line(`Build ${int(1, 9)}.${int(0, 40)}.${int(1000, 99999)} ${pick(["release", "experimental", "preview"])}`, "font-size:.75em")),
  build: () => at("left:0;right:0;top:0;display:flex;gap:44px", ["Wood", "Stone", "Copper", "Wheat", "Population", "Happiness"].map((x) => t(`${x} ${int(100, 9999)}`)).join(""), panel()) +
    at("right:30px;top:110px;width:360px", line(pick(["Blacksmith", "Lumber Camp", "Granary", "Watchtower", "University"]), "font-size:1.5em") + line(`Produces ${pick(things)}s every ${int(10, 90)} seconds`) +
      line(`Assigned workers: ${int(1, 12)}`) + range(4, () => line(`Upgrade: ${item()} (${int(100, 900)} gold)`, `color:${color()}`)).join(""), panel()) +
    at("left:30px;bottom:30px", range(5, () => line(`${pick(["Villagers are starving in", "Trade caravan reached", "Enemy scouts spotted near", "Research completed at", "Wildfire spreading towards"])} ${pick(places)}`, `color:${color()};margin:4px 0`)).join("")),
};

// ---- Logs: small letters, much of it, on one color.
const stamp = () => `${int(10, 23)}:${int(10, 59)}:${int(10, 59)}`;
const logLine = () => pick([
  () => `${stamp()} ${pick(["INFO", "WARN", "ERROR", "DEBUG"])} [${pick(parts)}] ${title(pick(parts))} ${pick(did)} after ${int(2, 9000)} ms`,
  () => `${stamp()} ${pick(["INFO", "WARN", "ERROR"])} ${pick(parts)}: could not open ${pick(parts)} (${pick(errors)})`,
  () => `   at ${title(pick(parts))}${title(pick(parts))}.${pick(["Load", "Update", "Connect", "Render", "Dispose", "Handle"])}(${title(pick(parts))}.cs:${int(10, 999)})`,
  () => `${stamp()} INFO ${title(pick(parts))} ${pick(did)}, ${int(2, 400)} ${pick(parts)} entries ${pick(did)}`,
  () => `${pick(["warning", "error"])}: unused ${pick(["variable", "import", "function", "argument"])} \`${pick(parts)}_${pick(things)}\` in ${pick(parts)}`,
  () => `${stamp()} ERROR ${pick(errors)}: ${pick(["unexpected", "missing", "corrupted", "duplicate"])} ${pick(parts)} for ${pick(names)} id=${hex(8)}`,
])();
const logColors = [["#0c0c0c", "#ccc"], ["#1e1e1e", "#d4d4d4"], ["#300a24", "#eee"], ["#002b36", "#93a1a1"], ["#fff", "#222"], ["#fdf6e3", "#586e75"], ["#282c34", "#abb2bf"]];
const tint = (s, dark) => (/ERROR|error/.test(s) ? (dark ? "#ff6b68" : "#c4001a") : /WARN|warn/.test(s) ? (dark ? "#e5c07b" : "#8a5a00") : "inherit");
const logs = {
  terminal: (w, h, size) => {
    const [back, fore] = pick(logColors), dark = back < "#8";
    return { style: `background:${back};color:${fore}`, html: `<div style="padding:10px;white-space:pre">${range(Math.floor(h / (size * 1.45)), () => { const s = logLine(); return line(s, `color:${tint(s, dark)}`); }).join("")}</div>` };
  },
  dialog: () => ({ style: "background:#4a6a8a", html: at("left:14%;top:20%;width:640px", `<div style="background:#f3f3f3;padding:9px 14px">${t(`${title(pick(parts))}.exe - ${pick(["Application Error", "System Error", "Runtime Library"])}`)}</div>
    <div style="padding:22px">${line(pick([`The instruction at 0x${hex(8)} referenced memory at 0x${hex(8)}. The memory could not be read.`, `The code execution cannot proceed because ${pick(parts)}${int(10, 99)}.dll was not found. Reinstalling the program may fix this problem.`, `The application was unable to start correctly (0xc${hex(7)}). Click OK to close the application.`]))}
    ${line(`Faulting module: ${pick(parts)}_${pick(parts)}.dll`, "margin-top:14px")}${line(`Exception: ${pick(errors)}`)}${line(`Report saved to Documents, reference ${hex(8)}`)}${line("Cancel", "display:inline-block;margin:18px 0 0 440px;padding:5px 26px;border:1px solid #888")}</div>`, "background:#fff;color:#111;box-shadow:0 8px 30px #0008") }),
  crash: () => ({ style: "background:#0067b8;color:#fff", html: `<div style="padding:7% 10%">${line("Your device ran into a problem and needs to restart.", "font-size:1.9em")}${line("We're just collecting some error information, and then we'll restart for you.", "font-size:1.4em;margin:18px 0")}${line(`${int(5, 95)}% complete`, "font-size:1.4em")}${line(`Stop code: ${pick(["MEMORY MANAGEMENT", "DRIVER POWER STATE FAILURE", "KERNEL SECURITY CHECK FAILURE", "WHEA UNCORRECTABLE ERROR", "VIDEO SCHEDULER INTERNAL ERROR"])}`, "margin-top:26px")}${line(`What failed: ${pick(parts)}${pick(parts)}.sys`)}${line(`Contact support and mention incident ${hex(8)} on ${pick(places)}`)}</div>` }),
  editor: (w, h, size) => ({ style: "background:#1e1e1e;color:#d4d4d4", html: `<div style="display:flex"><div style="width:210px;background:#252526;padding:10px">${line("EXPLORER", "opacity:.7")}${range(14, () => line(`${pick(parts)}_${pick(things)}.${pick(["rs", "dart", "py", "json"])}`, "margin:4px 0")).join("")}</div>
    <div style="padding:10px;white-space:pre">${range(Math.floor(h / (size * 1.5)) - 1, (i) => `<div><span style="color:#777">${String(i + 40).padStart(4)}  </span>${t(pick([`final ${pick(parts)} = ${pick(["await", "new"])} ${title(pick(parts))}${title(pick(things))}(${int(1, 500)});`, `if (${pick(parts)} == null) throw ${pick(errors)}();`, `// ${title(pick(talk))}`, `return ${pick(parts)}.${pick(did)};`, `${pick(["void", "bool", "String"])} ${pick(did)}${title(pick(parts))}() {`]), `color:${pick(["#9cdcfe", "#ce9178", "#6a9955", "#dcdcaa", "#d4d4d4"])}`)}</div>`).join("")}</div></div>` }),
};

// ---- Chats, on a computer and on a phone.
const chatThemes = [["#1c1f26", "#e6e8ee", "#2a2f3a", "#4b5fd1"], ["#ffffff", "#1b1b1f", "#eceef3", "#cfe3ff"], ["#0f1512", "#dbe7df", "#1c2a22", "#1f6b46"], ["#f4efe6", "#33291c", "#ffffff", "#f7d9a8"], ["#313338", "#dbdee1", "#383a40", "#5865f2"]];
const say = () => { const s = pick(talk); return pick([title(s), s, `${title(s)}!`, `${s} ${pick(["lol", "haha", "though", "please", "tonight"])}`, `${title(pick(names))}, ${s}?`]) + pick(["", "", "", " 😂", " 👍", " 🎮"]); };
const face = (who) => `<div style="width:36px;height:36px;border-radius:50%;flex:none;background:hsl(${(who.charCodeAt(0) * 47 + who.length * 31) % 360},50%,45%)"></div>`;
const chats = {
  rooms: (w, h) => {
    const [back, fore, box] = pick(chatThemes), people = some(names, 6);
    return { style: `background:${back};color:${fore}`, html: `<div style="display:flex;height:${h}px"><div style="width:220px;padding:14px;background:${box}">${line(`${pick(places)} Crew`, "font-weight:700;margin-bottom:12px")}${some(["general", "screenshots", "strategy", "announcements", "offtopic", "recipes", "hardware", "planning"], 7).map((x) => line(`# ${x}`, "margin:8px 0;opacity:.8")).join("")}</div>
      <div style="padding:16px;flex:1">${range(Math.floor(h / 72), () => { const who = pick(people); return `<div style="display:flex;gap:12px;margin-bottom:16px">${face(who)}<div>${t(who, "font-weight:700")} ${t(`${int(10, 23)}:${int(10, 59)}`, "font-size:.8em;opacity:.6")}${line(say())}</div></div>`; }).join("")}</div></div>` };
  },
  bubbles: (w, h) => {
    const [back, fore, box, mine] = pick(chatThemes), who = pick(names);
    return { style: `background:${back};color:${fore}`, html: `<div style="padding:14px;background:${box}">${t(who, "font-weight:700")} ${t(pick(["online", "typing...", "last seen yesterday"]), "font-size:.85em;opacity:.7")}</div><div style="padding:12px;display:flex;flex-direction:column;gap:9px">${range(Math.floor(h / 88), () => { const me = random() < 0.5; return `<div style="max-width:78%;align-self:${me ? "flex-end" : "flex-start"};background:${me ? mine : box};color:${me && /#4b5fd1|#1f6b46|#5865f2/.test(mine) ? "#fff" : fore};padding:9px 13px;border-radius:15px">${t(say())}</div>`; }).join("")}</div>` };
  },
};

const faces = () => {
  const from = [], root = path.join(__dirname, "node_modules/@fontsource");
  const add = (family, file, weight) => from.push(`@font-face{font-family:"${family}";font-weight:${weight};src:url("file://${file}")}`);
  for (const [family, id] of [["Roboto", "roboto"], ["Open Sans", "open-sans"], ["Noto Sans", "noto-sans"], ["Fira Code", "fira-code"], ["Ubuntu Mono", "ubuntu-mono"], ["Rajdhani", "rajdhani"], ["Bebas Neue", "bebas-neue"], ["Cinzel", "cinzel"], ["VT323", "vt323"], ["Exo 2", "exo-2"], ["Cascadia Code", "cascadia-code"]])
    for (const weight of [400, 700]) {
      const file = path.join(root, id, "files", `${id}-latin-${weight}-normal.woff2`);
      if (fs.existsSync(file)) add(family, file, weight);
    }
  const own = path.join(__dirname, "../../../app/fonts");
  for (const [family, file] of [["Atkinson Hyperlegible Next", "AtkinsonHyperlegibleNext"], ["Atkinson Hyperlegible Mono", "AtkinsonHyperlegibleMono"], ["Oswald", "Oswald"], ["Josefin Sans", "JosefinSans"], ["Pixelify Sans", "PixelifySans"]]) add(family, path.join(own, `${file}.ttf`), "100 900");
  return from.join("");
};

const plan = (i) => {
  const kind = i < 34 ? "game" : i < 67 ? "log" : "chat";
  if (kind === "game") {
    const [w, h] = pick([[1920, 1080], [1920, 1080], [2560, 1440], [1280, 720]]), size = Math.round((h / 1080) * int(17, 26));
    const layout = pick(Object.keys(games)), family = pick(random() < 0.12 ? fonts.pixel : fonts.game);
    return { kind, layout, w, h, scale: 1, family, size, style: `color:#fff;${edge()};font-weight:${pick([400, 700])}`, html: scene(w, h) + games[layout]() };
  }
  if (kind === "log") {
    const [w, h, scale] = pick([[1920, 1080, 1], [1100, 600, 1], [1280, 720, 1.5], [1536, 864, 1.25], [900, 420, 1]]), size = int(12, 16);
    const layout = pick(["terminal", "terminal", "terminal", "dialog", "crash", "editor", "editor"]), family = pick(/dialog|crash/.test(layout) ? fonts.plain : fonts.mono);
    return { kind, layout, w, h, scale, family, size, ...logs[layout](w, h, size) };
  }
  const phone = random() < 0.45, [w, h, scale] = phone ? [412, 892, 2.625] : pick([[1920, 1080, 1], [1280, 800, 1], [1536, 864, 1.25], [900, 560, 1]]), size = int(14, 16), layout = phone ? "bubbles" : "rooms";
  return { kind, layout: phone ? "phone" : "desktop", w, h, scale, family: pick(fonts.plain), size, ...chats[layout](w, h) };
};

(async () => {
  fs.mkdirSync(out, { recursive: true });
  const browser = await chromium.launch(), wanted = [];
  const sheet = path.join(out, "page.html");
  for (let i = 0; i < 100; i++) {
    const p = plan(i);
    fs.writeFileSync(sheet, `<!doctype html><meta charset="utf-8"><style>${faces()}*{box-sizing:border-box}body{margin:0;width:${p.w}px;height:${p.h}px;overflow:hidden;position:relative;font-family:"${p.family}","Noto Color Emoji";font-size:${p.size}px;line-height:1.4;${p.style}}</style>${p.html}`);
    const page = await browser.newPage({ viewport: { width: p.w, height: p.h }, deviceScaleFactor: p.scale });
    await page.goto(`file://${sheet}`);
    await page.evaluate(() => document.fonts.ready);
    if (!(await page.evaluate(async (f) => {
      await document.fonts.load(`16px "${f}"`);
      return document.fonts.check(`16px "${f}"`);
    }, p.family))) throw new Error(`no ${p.family}`);
    // Only words that are whole on the screen count, each by its own place.
    const seen = await page.evaluate(() => {
      const found = [];
      for (const el of document.querySelectorAll(".t")) for (const node of el.childNodes) {
        if (node.nodeType !== 3) continue;
        for (const m of node.data.matchAll(/[A-Za-z0-9]+/g)) {
          const r = document.createRange();
          r.setStart(node, m.index);
          r.setEnd(node, m.index + m[0].length);
          const b = r.getBoundingClientRect();
          found.push([m[0], b.left >= 0 && b.top >= 0 && b.right <= innerWidth && b.bottom <= innerHeight]);
        }
      }
      return found;
    });
    const count = {};
    for (const [word] of seen) count[word.toLowerCase()] = (count[word.toLowerCase()] || 0) + 1;
    const good = seen.filter(([word, whole]) => whole && word.length >= 4 && count[word.toLowerCase()] === 1).map(([word]) => word);
    if (good.length < 10) throw new Error(`picture ${i} (${p.layout}) has only ${good.length} words`);
    const jpeg = random() < 0.25, file = `${String(i).padStart(3, "0")}-${p.kind}.${jpeg ? "jpg" : "png"}`;
    await page.screenshot({ path: path.join(out, file), ...(jpeg ? { type: "jpeg", quality: 80 } : {}) });
    wanted.push({ file, kind: p.kind, layout: p.layout, font: p.family, size: Math.round(p.size * p.scale), words: some(good, 10) });
    await page.close();
  }
  await browser.close();
  fs.rmSync(sheet);
  fs.writeFileSync(path.join(out, "words.json"), JSON.stringify(wanted, null, 1) + "\n");
})();
