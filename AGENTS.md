# Viewer development

- Work in this checkout. After changing app code or resources, run
  `./scripts/check.sh` before handing back the app. It tests, builds, signs,
  and verifies the release at `Viewer.app` in the project root.
- Use windowless tests by default. Don't launch separate test apps or leave
  test windows or Finder alerts for Alex to dismiss.
- For changes to folder loading, scrolling or photo decoding, also run
  `./scripts/benchmark.py` on an idle Mac. Investigate regressions before
  moving the baseline. See `docs/benchmarks.md`.
- Don't write unit tests. End-to-end tests are welcome, but only for the happy
  path of a core scenario, such as opening a folder, browsing the grid, or
  viewing a photo. They confirm that the main features work. Don't use them to
  cover corner cases, error handling, or every branch. Before adding a test,
  check whether an existing one already covers the scenario.
- When the work is done and `./scripts/check.sh` passes, commit it without
  asking. Push too if the repository has a remote. Never force-push.
