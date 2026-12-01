# Release validation

Canonical version: 0.5.8+5008. Existing mobile workflow builds Android packages
and the unsigned iOS IPA, validates packages and creates the matching Release tag.
No manual tag push is needed.

Local validation: 31 mobile release-script tests passed. Version gate reports
build=true, version=0.5.8+5008. git diff --check passed. This release changes the
package version only; no user documentation or platform API update is required.
Remote compilation/publication and Apple device validation remain separate from
these local checks. Existing signing and iOS parity limits remain unchanged.
