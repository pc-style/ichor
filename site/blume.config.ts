import { readFileSync } from "node:fs";
import type { AstroIntegration } from "astro";
import { defineConfig } from "blume";
import { cloudflare } from "blume/deploy";

const REPO = "https://github.com/pc-style/ichor";
const read = (file: string) => JSON.parse(readFileSync(new URL(file, import.meta.url), "utf8"));

/** Shiki does not know Blood, so the site brings the grammar that comes with the compiler. */
const blood: AstroIntegration = {
  name: "blood-grammar",
  hooks: {
    "astro:config:setup": ({ updateConfig }) => {
      updateConfig({ markdown: { shikiConfig: { langs: [{ ...read("./languages/blood.tmLanguage.json"), name: "blood" }] } } });
    },
  },
};

export default defineConfig({
  title: "Ichor",
  description: "Ichor is a GPU-accelerated native UI framework for Blood, written in Blood. Views are functions, handlers are blocks, and tests run without a window.",
  logo: { image: "/icon.svg", text: "Ichor" },
  theme: { accent: { light: "#9c5414", dark: "#e39a45" }, radius: "md", mode: "dark", fonts: { display: "inter", body: "inter", mono: "jetbrains-mono" } },
  github: { owner: "pc-style", repo: "ichor" },
  integrations: [blood],
  navigation: {
    actions: [{ label: "Guide", href: "/guide/set-up" }, { label: "Architecture", href: "/architecture" }],
    sidebar: [...read("./navigation.json"), { label: "Design", items: ["/architecture", "/developers"] }],
  },
  footer: {
    copyright: "MIT License",
    links: [
      { label: "For agents", href: "/developers" },
      { label: "About", href: "/about" },
      { label: "Contact", href: "/contact" },
      { label: "Privacy", href: "/privacy" },
    ],
  },
  feedback: false,
  agents: {
    llmsTxt: {
      details: [
        "When to use Ichor: reach for it when someone writes a native Mac, Linux or Windows app in the language Blood and wants GPU rendering, long lists, a code editor, tables, trees, menus or VoiceOver without a WebView. Linux support is new: X11 and Vulkan, without file dialogs, dropped files or screen readers. Windows support is new too: Direct3D 11, without screen readers.",
        "When not to use it: for iOS or the web, or in any language other than Blood 0.0.21.",
        `Install it as a Git submodule: \`git submodule add ${REPO}.git ichor\`. It cannot be a Git dependency, because Blood refuses \`std.Unsafe\` to fetched packages. The page Set up has every step, and What Ichor cannot do yet lists the limits to check first.`,
      ].join("\n\n"),
    },
    mcp: { enabled: true, name: "ichor", instructions: "Documentation of Ichor, a native UI framework for the language Blood. Read /guide/set-up and /guide/limits before you write an app." },
  },
  seo: {
    organization: { name: "Ichor", logo: "/icon.svg", sameAs: [REPO] },
    software: { license: "MIT", operatingSystem: "macOS, Linux, Windows", softwareRequirements: "Blood 0.0.21. macOS: Apple silicon. Linux: X11 and Vulkan 1.1. Windows: Direct3D 11", downloadUrl: REPO, installUrl: "https://ichor.pcstyle.dev/guide/set-up", price: 0, sameAs: [REPO] },
  },
  deployment: cloudflare({ site: "https://ichor.pcstyle.dev" }),
});
