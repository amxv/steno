// The demo recording on the landing page. It is made up, in the exact text of `steno clips text`, which
// `Clip.text` in Sources/StenoCore/Clip.swift writes. Change both together.
export type Line = { at: string; kind: "said" | "clicked" | "seen"; text: string };

export const recording: { length: string; name: string; lines: Line[] } = {
  length: "0:14",
  name: "2026-12-26-101500",
  lines: [
    { at: "0:01", kind: "said", text: "When I click Sync, the whole list flashes." },
    { at: "0:04", kind: "clicked", text: '[clicked "Sync" button in Fieldnotes]' },
    { at: "0:04", kind: "seen", text: "[something flickered]" },
    { at: "0:07", kind: "said", text: "And this should say Saved, not Updated." },
    { at: "0:08", kind: "clicked", text: '[clicked "Updated" in Fieldnotes]' },
    { at: "0:10", kind: "said", text: "The mockup has it right." },
    { at: "0:12", kind: "clicked", text: '[clicked somewhere in Preview, window "mockup.png"]' }
  ]
};
