# Scope

Reduce repeated Dart hydration work in download ledger reloads while retaining
full native list reads, task ordering, generation/revision fences, progress and
retry behavior. Reuse an existing immutable DownloadTask only when the native
revision is unchanged. Compare the existing large-ledger reload benchmark
before and after, and verify a native revision change refreshes the task.

External Claude review is disabled on this machine.
