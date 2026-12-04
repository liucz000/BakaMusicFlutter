# Release dispatch review

Requested version is 0.6.2+6012. The only application edit is the pubspec version line; iOS bundle name/build remain sourced from Flutter. Local version validation, all 31 mobile CI tests and the 61-symbol production ABI check pass.

The version commit uses the CI skip marker to suppress the automatic dual-platform push workflow. Source commit 78675548 is pushed and dedicated ios-unsigned.yml run 47348676449 was dispatched manually with the optional Intel simulator disabled. Remote run identity matches that exact commit; version resolution passed and the sole Device Release for user signing job is in progress. The commit's workflow run list contains only this iOS run, with no Android build.

The requested push/dispatch is complete; successful Apple compilation, package upload and physical-device acceptance are not yet claimed. Private iOS living status was updated with the run link. No external Claude review was invoked and pre-existing staged work was excluded.
