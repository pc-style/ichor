// Makes the pages of the site from docs/GUIDE.md and docs/ARCHITECTURE.md.
//
// `lab/guide/guide_tests.blood` holds the code in the guide against the programs it comes from, so the site shows
// tested code as long as it takes the guide as it is. Nobody edits `site/docs/guide`: it is made again before each build.
import { cpSync, mkdirSync, readFileSync, rmSync, statSync, writeFileSync } from "node:fs";
import { basename, dirname, join, normalize } from "node:path";
import { fileURLToPath } from "node:url";

const SITE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(SITE, "..");
const SOURCE = "https://github.com/pc-style/ichor";

// The heading in the guide, the address of its page, and what search engines and agents read about it.
const PAGES = [
  ["What Ichor cannot do yet", "limits", "What is missing in this early version of Ichor: platforms, picture formats, controls and checks on real hardware."],
  ["Set up", "set-up", "Install Blood 0.0.19, add Ichor to your repository as a Git submodule, and run the first tests."],
  ["1. Open a window", "window", "The smallest Ichor app: a view, which is an ordinary function, and a main that opens it in a Mac window."],
  ["2. Change the state in a handler", "state", "Keep the app's data in one struct and change it in the block after a button. Ichor draws the result by itself."],
  ["3. Test it with clicks", "tests", "Test an Ichor app without a window, also on Linux, by naming controls the way a screen reader does."],
  ["4. Take text", "text-field", "Edit a string with ui.field, which handles the caret, selection, copying, undo and input methods."],
  ["5. Take a longer text", "editor", "Edit many lines with ui.editor and a Document that keeps the caret, the selection and what can be undone."],
  ["6. Show a list", "lists", "Show long lists with ui.list, which draws only the rows in view and keeps the state of each by its key."],
  ["7. Open a menu", "menus", "Open a menu from a button with ui.menu and ui.entry, with arrow keys, first letters and Escape built in."],
  ["8. Offer choices", "controls", "Use selects, checkboxes, switches, radio buttons, sliders and tabs that edit a value of your app."],
  ["9. Show a table", "tables", "Show rows and columns that the user can sort, resize and select, with the result kept in your state."],
  ["10. Give it a look", "styles", "Style an Ichor app with plain values, light and dark colors, and more contrast for those who ask for it."],
  ["11. Work in the background", "jobs", "Read files and use the network on a worker thread, and take the answer back into the state of the app."],
  ["12. Show a photo", "images", "Decode PNG and JPEG pictures on a worker, show them with ui.image, and take files dropped from Finder."],
  ["13. Ask before unsaved work is lost", "unsaved-work", "Ask \"Save changes?\" before a window closes, the app quits or the user logs out, with ui.before_close."],
  ["14. Fill the menu bar and ask for a file", "files", "Fill the Mac menu bar, open file dialogs, save safely with ichor.file, and follow changes on disk."],
  ["15. Split the window into panes", "panes", "Split a window with ui.divider and keep the size of each pane as a number in your state."],
  ["16. Write text with links", "rich-text", "Mix styles and links in one wrapped paragraph, and let the user select and copy the text."],
  ["17. Show files as a tree", "trees", "Show folders and files with ui.tree, and read each folder in the background when it opens."],
  ["18. Let a test look for trouble", "exploring", "Let ichor.testing click through an app at random and check rules on every screen that it reaches."],
  ["19. Ask the window why it looks as it does", "inspector", "Press Cmd-Alt-I to see the size, style and source line behind anything in a running Ichor window."],
  ["20. Build it for others", "ship", "Build a release, pack a Mac .app, declare the files it opens, and sign it for other people's Macs."],
  ["Mistakes that the compiler does not catch", "mistakes", "Mistakes in Ichor views that compile and still go wrong, and the test that finds each of them."],
  ["What the compiler says", "compiler-messages", "What Blood's compiler messages mean when they come from an Ichor view, and how to fix each one."],
  ["Where to look next", "examples", "Larger example programs in the Ichor repository, from a searchable list to several windows with one state."],
  ["How this page stays true", "tested-code", "How a test keeps every code block of this guide equal to a program that compiles and passes its tests."],
];
const GROUPS = [
  ["Start", ["set-up", "window", "state", "tests", "limits"]],
  ["Controls", ["text-field", "editor", "lists", "menus", "controls", "tables", "trees", "panes", "rich-text", "images", "styles"]],
  ["A whole app", ["jobs", "unsaved-work", "files", "exploring", "inspector", "ship"]],
  ["Reference", ["mistakes", "compiler-messages", "examples", "tested-code"]],
];

/** The anchor that GitHub gives a heading, which is what the links in the guide use. */
const anchor = (heading) => heading.toLowerCase().replace(/[^\p{L}\p{N}\s_-]/gu, "").trim().replace(/\s/g, "-");
const fail = (why) => { throw new Error(`pages.mjs: ${why}`); };

/** The lines of a text, and whether each one is code. */
function* lines(text) {
  let code = false;
  for (const line of text.split("\n")) {
    const fence = line.startsWith("```");
    yield { line, code: code || fence };
    if (fence) code = !code;
  }
}

const sections = [];
for (const { line, code } of lines(readFileSync(join(ROOT, "docs/GUIDE.md"), "utf8"))) {
  if (!code && line.startsWith("## ")) sections.push({ heading: line.slice(3), text: [] });
  else sections.at(-1)?.text.push(line);
}

// Where each anchor of the guide is now.
const places = new Map();
for (const section of sections) {
  const page = PAGES.find(([heading]) => heading === section.heading) ?? fail(`no page for "${section.heading}"`);
  [, section.slug, section.description] = page;
  places.set(anchor(section.heading), `/guide/${section.slug}`);
  for (const { line, code } of lines(section.text.join("\n"))) {
    if (!code && line.startsWith("### ")) places.set(anchor(line.slice(4)), `/guide/${section.slug}#${anchor(line.slice(4))}`);
  }
}
if (sections.length !== PAGES.length) fail(`${PAGES.length} pages for ${sections.length} sections`);

/** Leads a link from a file in `docs/` to its page, or to the source on GitHub. */
function lead(target) {
  if (/^https?:/.test(target)) return target;
  if (target.startsWith("#")) return places.get(target.slice(1)) ?? fail(`nothing at ${target}`);
  const [file, part] = target.split("#");
  const path = normalize(join("docs", file));
  if (path === "docs/ARCHITECTURE.md") return "/architecture";
  if (path === "docs/GUIDE.md") return part ? (places.get(part) ?? fail(`nothing at ${target}`)) : "/guide/set-up";
  const found = statSync(join(ROOT, path));
  if (path.endsWith(".png")) {
    cpSync(join(ROOT, path), join(SITE, "public/guide", basename(path)));
    return `/guide/${basename(path)}`;
  }
  return `${SOURCE}/${found.isDirectory() ? "tree" : "blob"}/main/${path}${part ? `#${part}` : ""}`;
}

/** A page from the text under a heading. Its own headings move up by `up` levels. */
function page({ title, label, description, order, text, up }) {
  const body = [];
  for (const { line, code } of lines(text)) {
    if (code) { body.push(line); continue; }
    const linked = line.replace(/\]\(([^)\s]+)\)/g, (_, target) => `](${lead(target)})`);
    body.push(up && linked.startsWith("###") ? linked.slice(1) : linked);
  }
  const head = { title, description, sidebar: { label, order } };
  return `---\n${JSON.stringify(head, null, 2)}\n---\n\n${body.join("\n").trim()}\n`;
}

rmSync(join(SITE, "docs/guide"), { recursive: true, force: true });
mkdirSync(join(SITE, "docs/guide"), { recursive: true });
mkdirSync(join(SITE, "public/guide"), { recursive: true });
const order = GROUPS.flatMap(([, slugs]) => slugs);
for (const { heading, slug, description, text } of sections) {
  const title = heading.replace(/^\d+\. /, "").replace("How this page stays true", "How this guide stays true");
  if (!order.includes(slug)) fail(`${slug} is in no group`);
  writeFileSync(join(SITE, "docs/guide", `${slug}.md`), page({ title, label: title, description, order: order.indexOf(slug) + 1, text: text.join("\n"), up: true }));
}
const architecture = readFileSync(join(ROOT, "docs/ARCHITECTURE.md"), "utf8").replace(/^# .*\n/, "");
writeFileSync(join(SITE, "docs/architecture.md"), page({
  title: "How Ichor works inside", label: "Architecture", order: 90, text: architecture,
  description: "The design of Ichor and the reasons for it: views, state, layout, text, rendering, input and what is still open.",
}));
writeFileSync(join(SITE, "navigation.json"), `${JSON.stringify(GROUPS.map(([label, slugs]) => ({ label, items: slugs.map((slug) => `/guide/${slug}`) })), null, 2)}\n`);
console.log(`${sections.length + 1} pages`);
