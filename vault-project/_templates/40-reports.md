---
project: __PROJECT__
instance: ippang
type: reports
tags: [ippang, reports]
---

# __PROJECT__ — Build & test reports

Newest first. Each entry is appended by `_instance/scripts/build-report.sh`
after a real Gradle run, so an entry existing means the tasks actually ran —
the result field says whether they passed.

Screenshot counts come from Roborazzi, which renders every `@Preview` on the
JVM through Robolectric. "changed" means a preview no longer matches its
committed baseline in `src/test/screenshots/`; that is either a regression or
an intended UI change you should re-record with `./gradlew recordRoborazziDebug`.

Full build logs stay on disk and are linked, never pasted — they are long and
can contain paths and tokens the vault should not replicate.

<!-- entries appended below -->
