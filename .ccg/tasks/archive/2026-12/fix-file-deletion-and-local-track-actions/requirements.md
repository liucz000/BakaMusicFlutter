# Requirements and implementation plan
Concrete P0 acceptance: local listeners can intentionally remove songs from lists without deleting originals, and can explicitly delete an authorized original with confirmed filesystem/provider success. Download deletion must remove the finalized artifact rather than only its ledger entry.

1. Download owner: reproduce actual-file retention, repair artifact-path/native ownership deletion, keep record on deletion failure, test real audio/video/sidecar artifacts.
2. Local native owner: persistent index removal/exclusion, native exact original identity and directory authorization, deletion completion only after actual I/O, native and boundary tests.
3. Android adapter owner: SAF exact document deletion and MediaStore system consent lifecycle with cancellation/failure distinction, no copy fallback or broad permissions.
4. Parent integration: typed service facade/notifications, shared local track menu and explicit destructive confirmation, contextual list-removal ownership; localization and current documentation as needed. Preserve unrelated dirty UI edits.
5. Validate host native/service/UI/platform compilation checks, inspect diff and local review; no external Claude calls. Update private iOS status honestly, archive and atomic commit(s) for coherent fixes. No push/device claims.

Copy: “从列表移除” preserves the original; current playlist/favorites callback owns contextual removal. In a source/all-song list, remove from the local index without deleting the file. “删除本地文件” warns it affects the actual original, requires confirmation, and reports cancellation/refusal without removing the row. Keep raw errors in developer logs rather than ordinary success messages.
