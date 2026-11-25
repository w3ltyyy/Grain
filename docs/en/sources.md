# Sources

[← README](../../README.md)

A source is a server that answers search requests. Grain has no built-in addresses: you add the ones you use in **Settings → Sources**. Several sources work together; duplicates are merged.

| I want | Choose |
| --- | --- |
| Many trackers in one place | [Jackett](#jackett) |
| A modern interface, per-tracker addresses | [Prowlarr](#prowlarr) |
| No server at all | [Stremio add-on](#stremio-add-ons) |
| My own aggregator for Russian-language trackers | [JacRed](#jacred) |

> [!TIP]
> Not sure? Start with Jackett.

## Jackett

**1. Run Jackett** on a computer, NAS, or server.

- Windows, macOS, Linux: installers on [github.com/Jackett/Jackett](https://github.com/Jackett/Jackett).
- Docker:

  ```bash
  docker run -d --name jackett -p 9117:9117 -v jackett:/config --restart unless-stopped lscr.io/linuxserver/jackett:latest
  ```

**2. Add indexers.** Open `http://localhost:9117`, press **Add indexer**, choose the ones you need.

**3. Find the address of the computer** in your network, for example `192.168.1.10`:

| System | Where |
| --- | --- |
| macOS | System Settings → Wi‑Fi → Details |
| Windows | `ipconfig` in Terminal |
| Linux | `hostname -I` |

**4. Add it to Grain.**

| Field | Value |
| --- | --- |
| Address | `http://192.168.1.10:9117` |
| Key | **API Key** from the top right corner of the Jackett page |

If the device cannot connect, enable **External access** in Jackett and allow port 9117 in the firewall.

To use a single indexer, paste its **Copy Torznab Feed** link as the address.

## Prowlarr

**1. Run Prowlarr.**

- Installers: [prowlarr.com](https://prowlarr.com).
- Docker:

  ```bash
  docker run -d --name prowlarr -p 9696:9696 -v prowlarr:/config --restart unless-stopped lscr.io/linuxserver/prowlarr:latest
  ```

**2. Add an indexer** under **Indexers → Add Indexer**.

**3. Open its details** and copy **Torznab Url**. It ends with a number and `api`, for example `http://192.168.1.10:9696/1/api`. If it contains `localhost`, replace it with the address of the computer.

**4. Copy the key** from **Settings → General → API Key**.

Each Prowlarr indexer is a separate source in Grain.

## Stremio add-ons

1. Open the page of the add-on and configure it if needed.
2. Copy the link that ends with `manifest.json`. Links starting with `stremio://` also work.
3. Paste it as the address. No key is needed.

The add-on must provide torrents. Add-ons with direct links only are not supported.

## JacRed

For your own [JacRed](https://github.com/jacred-fdb/jacred) server:

1. Install it following the project documentation.
2. Paste the server address, for example `http://192.168.1.10:9117`.
3. Enter a key only if you set one.

JacRed finds titles by IMDb number, so results are more accurate than with text search.

## Access away from home

A home server is reachable only in your network. To use it elsewhere:

- connect through a VPN such as Tailscale or WireGuard, or
- publish it over HTTPS with a password or key.

iOS allows plain HTTP only for local addresses. Servers with a domain name need HTTPS.

## Adding by link

A link adds a source in one tap. Grain asks for confirmation.

```
grain://source?url=<address>&key=<key>&name=<name>&tr=<tracker>
```

Only `url` is required. `tr` adds an announce tracker and can repeat. Values must be URL-encoded.

## Managing

- The switch turns a source off without deleting it.
- **…** deletes it.
- The dot shows how the source answers searches: green is fast, yellow is slow, red is not responding.
- On linked devices sources sync automatically, encrypted end to end.

## Troubleshooting

| Message | What to do |
| --- | --- |
| The address is not responding | Open the address in a browser on the same device. Check Wi‑Fi, firewall, and port. |
| Invalid access key | Copy the key again without spaces. |
| Unknown format | The address must be one of the types above. For Prowlarr include the number and `/api`. |
| No releases found | Search for the original title on the source page. If it is empty there too, add another indexer. |
