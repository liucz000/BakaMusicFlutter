# Requirements

Online plugin URL imports must identify the BakaMusic client so source hosts that reject missing User-Agent can return the original script. Preserve URLs, workspace permits, cancellation, redirects, UTF-8 validation and transfer limits. The change belongs to native source transport; no authoring protocol changes are needed.

# Analysis

The desktop downloader uses Axios, which supplies a User-Agent. Native source requests supplied Accept and Accept-Encoding but no User-Agent. Controlled live requests returned 403 without a User-Agent and 200 with BakaMusic/1.0, browser or Axios agents. Cache refresh alone still returned 403. No endpoint credentials or downloaded script are recorded.

# Implementation

Identify source downloads as BakaMusic/Flutter and make the existing declared/chunked capacity fixture reject anonymous clients. Local analysis/review replaces unavailable external Claude calls under the machine override.
