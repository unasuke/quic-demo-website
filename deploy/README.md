# deploy

- `systemd/`, `sysctl.d/`: samples of what the VPS has. The real ones are in
  unasuke/infra (itamae), which these follow.
- `apt/`: the apt repository of the VPS's Ruby (sorah-rbpkg), its key and the
  pin of the series, for `bin/install-ruby`.
- `bin/`: the scripts of deploy.yml and interop.yml.
  - `install-ruby`, `bundle-install`, `build-docs`, `check`: on the runner.
  - `activate`, `rollback`, `activate-interop`: on the VPS, as `deploy`. The
    runner sends each over ssh (`ssh ... bash -s < deploy/bin/activate`), so
    they need not be on the VPS first.
