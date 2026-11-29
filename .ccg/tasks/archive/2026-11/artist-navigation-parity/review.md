# Integration review

External Claude calls are prohibited by the explicit machine-wide user override. Independent repository owners analyzed and tested their scopes; root reviewed the combined client/provider contract and diffs locally.

Verified boundaries: client search/player already share the same menu entry, so routing fixes belong in common native artist identity/reference preservation and collection header enrichment. Preserve actual artist IDs/provider ownership and canonical artist kind/type; never use song artwork as an online artist portrait. Client detail hydration must dispatch as artist, not a song with the same numeric ID. Both song and album responses enrich the same header without empty-field overwrite.

Review findings addressed by owners: conflicting preserved type fields in native artist references; internal KW/Soda and public MG artist entities.get dispatch; actual client request widths rather than smaller probes; original KW pcjson=1 instead of parsing/evaluating single-quoted payloads; internal distributed sources use LF. Public/internal API families remain independent and AM is excluded.

Observed source causes: internal KG rejects songs100 and albums30, while50/20 work; Soda track artist references previously used account IDs and fixed upstream batches require bounded local paging; public MG malformed unused subTitle1 payload was repaired only by an Axios transform absent from V2. These are covered by source-shaped and native requests. Validation/deployment outcomes will be recorded after owners finish.

## Final verification and delivery

Client commits98b9cc8 and0715961 are local only, as requested standing push authorization covers plugin repositories. Artist work:44 Flutter tests including both More entry points, direct artist search, async header hydration, disposal, existing album/identity and three navigation guards;3 Rust identity tests. Artwork work:31 Flutter tests plus3 real native transport tests; actual20MiB managed fetch/cache passes against rebuilt DLL, declared/chunked>20MiB reject, smaller explicit request limits remain enforced. Artwork analyzer clean; artist checks have8 baseline informational notices, no errors/warnings. Native DLL rebuilt and exercised; no Android device evidence claimed.

Internal commitsd1080b2/07631e1 pushed and deployed only through template API: KG/KW1.1.0, Soda/Soda-K1.0.8, WY1.0.6.526 native-enabled plugin tests pass. All7template readbacks and12personalized download/native admissions pass; all4origins return identical changed5templates and health/ready, serverbuild unchanged. Actual deployed KG pages50+50songs/20+20albums, Soda/Soda-K100+100songs/30+2albums are disjoint. Private deploy evidence retained outside Git.

Public commits8b341b7/9324801 pushed; Vercel success.563 total tests:539pass24optional skips0failure. All10requested V1/V2 published variants show expected versions; all5V2downloads pass native lean admission. Actual published artist images hydrate for WY/KG/KW/MG/Bili; published MG returns50artist songs. NetEase original12132197bytes→500px285041bytes on its original CDN, supplementing the user-requested20MiBloader limit. AM unchanged.
