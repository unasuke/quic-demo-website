# quic-demo-website

The demo site of two QUIC implementations in Ruby, served over HTTP/3 only:

- [raiha.unasuke.dev](https://raiha.unasuke.dev/): [raiha](https://github.com/unasuke/raiha)
- [quic-ruby.unasuke.dev](https://quic-ruby.unasuke.dev/): [quic](https://github.com/unasuke/quic-ruby) and [http3](https://github.com/unasuke/http3-ruby)

Each runs the latest commit of the implementations' main branches. A visitor can download the qlog of their own connections, read the documentation generated from that commit at `/docs/`, and see the results of the QUIC Interop Runner at `/interop/`.

## Layout

| Path | What |
| --- | --- |
| `shared/` | The Rack application of both hosts |
| `raiha/`, `quic-ruby/` | Each host's Gemfile, `site.rb` and `server.rb` |
| `interop-viewer/` | The results page of the QUIC Interop Runner, adapted |
| `deploy/` | The scripts of deploys, and samples of the VPS's configuration (the real ones are in unasuke/infra) |
| `test/` | Tests of the application and of both servers |

## Development

```sh
deploy/bin/bundle-install raiha     # or quic-ruby
deploy/bin/build-docs raiha         # /docs/
bin/dev raiha                       # http://127.0.0.1:9292/ over HTTP/1.1, without qlog
cd raiha && bundle exec ruby ../test/run.rb
```

`server.rb` takes its settings from the environment (`QUIC_DEMO_HOST`, `QUIC_DEMO_BIND`, `QUIC_DEMO_TLS_CERT`, `QUIC_DEMO_TLS_KEY`, `QUIC_DEMO_QLOG_DIR`, `QUIC_DEMO_INTEROP_DIR`); see its header.

## Deployment

- `deploy.yml` deploys a host when the main branch of its implementation passes CI (`repository_dispatch`), when this repository's main changes, or by hand.
- `interop.yml` takes in the results of an implementation's `interop.yml`.

Both reach the VPS with SSH through [opkssh](https://github.com/openpubkey/opkssh), with GitHub Actions' OIDC.

## License

`interop-viewer/` is adapted from the [QUIC Interop Runner](https://github.com/quic-interop/quic-interop-runner) under the Apache License 2.0 (`interop-viewer/LICENSE.md`). The libraries in `interop-viewer/vendor/` are under their own licenses (`interop-viewer/vendor/README.md`).
