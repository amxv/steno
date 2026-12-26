export const siteConfig = {
  name: "steno",
  strapline: "Dictation and screen recording for macOS",
  description: "Dictate into any text field, or record your screen and give a coding agent a timestamped transcript of what you said and clicked.",
  repoUrl: "https://github.com/amxv/steno"
} as const;

export const docCategories = ["Start", "Guides", "Operations", "Reference"] as const;

export const primaryNav = [
  { href: "/docs", label: "Docs" },
  { href: "/changelog", label: "Changelog" },
  { href: siteConfig.repoUrl, label: "GitHub", external: true }
];
