# Implementation plan

1. Client first: define app-level resolver binding policy using the seven exact public V2 IDs cc.baka.{am,wy,qq,kg,kw,mg,bilibili}; require matching {platform}.v1 and media.prepare. Keep generic V2 authoring contracts independent from this application policy. Enforce in Rust registry admission and Dart bridge/UI. Internal lyra.mesh.* remains independently usable through its own media source.
2. Verify client binding, playback/download routing and rollback behavior; commit coherent client change before editing plugin implementations.
3. Internal LyraMesh: preserve internal upstream logic, format all manifests and files consistently, rename packages lyra.mesh.*, release all at 1.0.0.
4. Public repository: latest V1 restored to 20bfcc9, recovery branch saved. Preserve V1 implementation/routes; separately port public implementations into V2 templates and distribution routes, IDs cc.baka.*, all versions 1.0.0. Never copy internal upstream code.
5. Verify provider behavior, distribution, documentation and formatting; review, commit and archive task.

Ownership for client stage: root owns Dart app policy, bridge, UI, Dart tests and task/docs; native worker owns Rust application registry policy and related Rust regression tests. No external Claude calls.
