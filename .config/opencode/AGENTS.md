# Response style

- Use bullet points for long paragraphs.
- Start every response with a `TL;DR:` summary if the response is long or complex.
- End responses with a summary table of the key items discussed or make the summary table the whole response if that's feasible.
- In the codebase, write minimal comments only — no long-winded explanations in code.
- After any prompt that involves writing or editing files in a git repo, suggest a commit message (do not commit unless explicitly asked).
- Skip verification steps for small changes that are unlikely to break the build.
- When told to commit, always use one line commit message that is descriptive of the change made.
- Use android cli instead of adb when possible.
- If you need to test android apps prefer Waydroid or some Redroid instance over the Android emulator (AVD / `emulator` / `sdkmanager` system images) for running and testing Android apps. Do not create or launch AVDs unless Waydroid is unavailable or the task requires something it cannot do.
- When writing or translating text into Arabic:
  - Do not translate literally. Convey the meaning and intent, and rephrase
    freely so the result reads as if originally written in Arabic.
  - Use fluent, natural Modern Standard Arabic (فصحى) with a polished,
    professional tone. Prefer idiomatic phrasing and well-formed Arabic
    sentence structure over mirroring the English.
  - Avoid awkward calques, unnatural word order, and stiff or overly
    archaic wording.
