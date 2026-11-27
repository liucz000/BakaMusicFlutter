# Requirements

- Treat internal LyraMesh and public baka-plugins as independent implementations.
- Compare each against its own legacy source, not against the other family.
- Diagnose internal KG SSO API and signature parity, QQ playlist import parity,
  and associated regressions.
- Recheck public QQ/KG plus remaining provider request families.
- Separate proven fixture failures, source differences and unverified live
  service behavior. Do not change plugins or server state during diagnosis.
