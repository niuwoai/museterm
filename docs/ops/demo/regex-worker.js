"use strict";
self.onmessage = ({data: {pattern, flags, sample}}) => {
  try {
    if (!pattern || !/^[gimsu]*$/.test(flags)) throw new Error();
    const re = new RegExp(pattern, flags);
    const matches = flags.includes("g") ? sample.matchAll(re) : [re.exec(sample)].filter(Boolean);
    const lines = [];
    for (const match of matches) {
      if (lines.length === 100) {
        self.postMessage({text: lines.join("\n"), note: "Showing the first 100 matches."});
        return;
      }
      lines.push(match.index + "  " + JSON.stringify(match.slice(0, 12)).slice(0, 480));
    }
    self.postMessage({text: lines.join("\n") || "No matches", note: lines.length + " found · full match then up to 11 groups, 480 characters per row"});
  } catch {
    self.postMessage({error: "Check the pattern and flags. Use each supported flag at most once."});
  }
};
