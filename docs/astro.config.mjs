import { defineConfig } from "astro/config";
import zueDocs from "zuedocs/astro";

export default defineConfig({
  site: "https://steno.ashray.xyz",
  output: "static",
  integrations: [zueDocs()]
});
