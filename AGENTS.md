# Viewer development

- Work in this checkout. After changing app code or resources, run
  `./scripts/check.sh` before handing back the app. It tests, builds, signs,
  and verifies the release at `Viewer.app` in the project root.
- Use windowless tests by default. Don't launch separate test apps or leave
  test windows or Finder alerts for Alex to dismiss.
