export const siteConfig = {
  name: "steno",
  strapline: "Dictation for macOS",
  description: "Speak into any text field with a menu bar shortcut, optional cleanup and your own vocabulary.",
  repoUrl: "https://github.com/amxv/steno"
} as const;

export const docCategories = ["Start", "Guides", "Operations", "Reference"] as const;

export const primaryNav = [
  { href: "/docs", label: "Docs" },
  { href: "/changelog", label: "Changelog" },
  { href: siteConfig.repoUrl, label: "GitHub", external: true }
];
