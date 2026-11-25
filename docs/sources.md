# Sources

Grain has no built-in addresses. Add a source in **Settings → Sources**: paste the address and, if required, the key. Several sources work together; duplicates are merged.

| Type | Address | Key |
| --- | --- | --- |
| Jackett | `http://192.168.1.10:9117` or a Torznab feed link | API Key from the Jackett page |
| Prowlarr | Torznab Url of an indexer, for example `http://192.168.1.10:9696/1/api` | Settings → General → API Key |
| Stremio add-on | Link ending with `manifest.json` | Not needed |
| JacRed | Server address | Only for private servers |

Notes:

- A local server must be reachable from the device: same Wi‑Fi or VPN.
- Stremio add-ons must provide torrents (`infoHash`). Direct links are not supported.
- On linked devices sources are synced automatically, encrypted end to end.

## Adding by link

```
grain://source?url=<address>&key=<key>&name=<name>&tr=<tracker>
```

Only `url` is required; `tr` can repeat. Values must be URL-encoded. Grain asks for confirmation before adding.

## Troubleshooting

- **The address is not responding** — open it in a browser on the same device.
- **Unknown format** — make sure it is one of the types above.
- **No releases found** — check that the source itself returns results for the original title.
