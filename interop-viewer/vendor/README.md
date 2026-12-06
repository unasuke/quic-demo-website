# vendor

The libraries the results page of the QUIC Interop Runner loads from CDNs,
served from here instead. Each file is the one the runner's `web/index.html`
names, checked against the SRI hash it gives where it gives one.

| File | From | License |
| --- | --- | --- |
| `bootswatch/bootstrap.min.css` | Bootswatch 4.5.2, Flatly | MIT |
| `gh-fork-ribbon/gh-fork-ribbon.min.css` | github-fork-ribbon-css 0.2.3 | MIT |
| `font-awesome/` | Font Awesome 4.7.0 | CSS: MIT, fonts: SIL OFL 1.1 |
| `jquery/jquery.slim.min.js` | jQuery 3.5.1, slim | MIT |
| `popper.js/popper.min.js` | Popper.js 1.16.1, UMD | MIT |
| `bootstrap/bootstrap.min.js` | Bootstrap 4.5.2 | MIT |

`bootswatch/bootstrap.min.css` has had its `@import` of the Lato font from
Google Fonts taken out, as the page's CSP loads nothing from elsewhere; the
page falls back to the system's fonts.
