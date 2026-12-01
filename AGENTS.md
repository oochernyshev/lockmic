# Repository workflow

- Make every repository change on a branch created from the current `main`.
- Push the branch and open a pull request targeting `main`.
- Merge changes into `main` only through a pull request. Do not commit or push directly to `main`.
- Apply this rule to code, documentation, configuration, and release/version changes.
- Prepare releases on a `release/X.Y.Z` branch with `Scripts/release.sh X.Y.Z -m "summary"`. Merge its PR before running `Scripts/release.sh publish X.Y.Z` on updated `main`.

# Website deployment

- The site in `website/public/` is hosted at https://lockmic.com/ on Firebase Hosting (project `lockmic-11c1a`).
- Cloud Build trigger `LockMic-main-deploy` in `us-central1` automatically runs `cloudbuild.yaml` when changes to `website/public/**`, `firebase.json`, `.firebaserc`, `firestore.rules`, `firestore.indexes.json`, or `cloudbuild.yaml` reach `main`. It deploys Hosting and Firestore rules.
- The existing `LockMic-release-deploy` trigger also deploys release tags. The GitHub Actions workflow `Deploy Firebase Hosting` is manual-only.
- After merging a site change, check the Cloud Build result and verify the change on https://lockmic.com/. The Firebase Hosting address https://lockmic-11c1a.web.app/ can also be used to check the deployed site.
