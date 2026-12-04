# Requirements

- Answer the user's comparison with the blur before black-edge fixes, not the later segmented implementation measured in the previous task.
- Identify the pre-seam baseline from d7161a7e's parent, 1e332af3: ClipRect and one unbounded Gaussian BackdropFilter; preserve the historical filter arguments.
- Use the existing isolated profile harness on the attached phone with the exact current candidate. Keep sigma, tint, scene, resolution and frame attribution matched.
- Measure small/normal and expanded header heights with A/B/B/A phases and actual engine frame IDs. Keep sample tails, not just medians; distinguish device scene measurements from whole-app experience.
- Do not modify production UI or unrelated concurrent files. Diagnostic changes remain ignored; archive a concise report and commit only this task record.
- External Claude calls remain disabled. Use local baseline review and actual device measurements.
