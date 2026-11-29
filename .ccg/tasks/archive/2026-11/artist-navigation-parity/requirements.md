# Acceptance matrix

Client: search-song More and player-detail More use the same artist navigation/enrichment contract. Retain typed IDs, platform reference fields, artist image metadata and provider ownership through Rust identity parsing. Artist pages hydrate valid metadata consistently from detail, song and album responses; empty fields cannot erase existing non-empty metadata. Keep AdaptivePageRoute and shared CollectionView.

Internal (D:/Github/Music/LyraMesh/assets/plugins): QQ working control; WY missing artist images from search/player song More; KW missing image from player but search works; KG artist songs and albums fail including direct artist search; JOOX missing images; Soda and Soda-K images work but both member lists empty. Preserve each internal platform's own protocol and source credentials. Do not replace internal APIs with public implementations.

Public (D:/Github/Music/baka-plugins/plugins and plugins/v2): WY same missing images; KG no artist image; KW player/search mismatch; MG artist albums and image work but artist songs fail; Bilibili image absent from search-derived artist reference but present from player. Do not modify AM. Maintain V1/V2 and distribution/docs/version consistency.

Validate independent upstream examples locally using actual source APIs and appropriate native/plugin/client tests. Source fixture success and host-native tests are separate from device proof. Push/deploy public and internal plugin repositories under standing authorization, with readback/integrity verification; client is committed locally only unless requested otherwise.

Latest explicit user steering: increase client image loading limit from10MiB to20MiB consistently in Dart and Rust, preserving smaller caller-provided limits and corresponding image-publication acceptance. Keep NetEase500pxartist thumbnails as a bandwidth optimization. Do not silently expand unrelated download/tag-embedding policies. Add body-boundary regressions and test the rebuilt native library.
