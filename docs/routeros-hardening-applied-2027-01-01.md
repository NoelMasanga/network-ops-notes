# RouterOS hardening — change log from a live production router

Applied to a remotely-managed MikroTik hAP ac³ (RouterOS 7.25.2, ARM) sitting 12,000 km
away with no on-site staff. Every change below was verified from an external vantage
point, not from the LAN side. Addresses are placeholders.

The router carries a WISP distribution network, so this was production: changes were
additive or reversible, and each was verified before the next.

## Starting point

Default MikroTik configuration plus accumulated drift:

- Back To Home VPN **enabled**, and its interface sitting in the `LAN` list
- PPTP, L2TP and SSTP servers all **enabled**
- Five VPN accept rules sitting **above** the input chain's catch-all drop:
  `udp/500`, `udp/4500`, `udp/1701`, `tcp/1723`, `tcp/443`
- Winbox accept rule **below** the drop, with no source restriction
- A stale, disabled WireGuard interface with no peers or routes
- Logging to memory only (1000-line ring buffer, ~3 hours at line rate)

## Changes applied, in order

### 1. Back To Home: revoked

```
/ip/cloud/set back-to-home-vpn=disabled
```

Why: enabling it adds `back-to-home-vpn` to the **`LAN` interface list** dynamically,
so anyone admitted through MikroTik's cloud relay inherits LAN-level trust — including
Winbox. Deleting the list member does not stick; only disabling the feature does.

Verified:

```
/ip/cloud/print                             → revoked-and-disabled
/interface/list/member/print where list=LAN → only bridge
/ip/firewall/filter/print where chain=input → its udp accept is gone
```

### 2. Least-privilege automation account

```
/user/group/add name=hermes-ro policy=read,ssh
/user/add name=hermes group=hermes-ro password=<generated>
/user/ssh-keys/add key="ssh-ed25519 AAAA..." user=hermes
```

Note: `read,ssh` — deliberately **not** the built-in `read` group, which includes
`reboot` and `sensitive`. Once a user has an SSH key, RouterOS refuses password auth
for that user, so the password becomes a one-time artefact.

Confirmation the privilege is real, not assumed — a write operation is rejected:

```
/system/package/update/check-for-updates
not enough permissions (9)
```

### 3. Management services scoped

```
/ip/service/disable telnet,ftp,www,api
/ip/service/enable ssh
/ip/service/set ssh address=<LAN>,100.64.0.0/10
/ip/service/set winbox address=<LAN>,100.64.0.0/10
```

Both ranges because a Tailscale subnet router may SNAT forwarded traffic to its own
LAN IP or pass the original `100.64.x` source — narrowing before seeing a login in
`/log` will lock you out.

### 4. PPTP: server, rule and credential removed

Trigger: 112 failed authentications in a three-hour window from five source IPs,
including attempts at a **real** account name.

```
/interface/pptp-server/server/set enabled=no
/ip/firewall/filter/remove [find comment="allow pptp"]
/ppp/secret/disable [find name="vpn"]
```

RouterOS states the case itself, in the config: *"PPTP connections are considered
unsafe, it is suggested to use a more modern VPN protocol instead."*

### 5. L2TP, SSTP and IPsec: shut down

Both servers were **enabled** — not just ports open — with IPsec present only as
L2TP's transport (one dynamic peer, no static peers or policies). No enabled PPP
secret existed, so nothing could authenticate either.

Applied inside **safe mode** (interactive session; all changes revert if the session
drops):

```
/interface/l2tp-server/server/set enabled=no
/interface/sstp-server/server/set enabled=no
/ip/firewall/filter/remove [find comment="allow IPsec NAT"]
/ip/firewall/filter/remove [find comment="allow IKE"]
/ip/firewall/filter/remove [find comment="allow l2tp"]
/ip/firewall/filter/remove [find comment="allow sstp"]
```

### 6. Winbox rule made explicit

The accept sat **below** the catch-all drop and matched every interface. It worked
only because LAN traffic isn't dropped by `in-interface-list=!LAN` and fell through.

```
/ip/firewall/filter/move [find comment="NEW ZEALAND WINBOX"] destination=4
/ip/firewall/filter/set  [find comment="NEW ZEALAND WINBOX"] in-interface-list=LAN
```

## End state

```
/ip/firewall/filter/print where chain=input

0  accept established,related,untracked
1  NEW ZEALAND WINBOX   tcp 8291  in-interface-list=LAN
2  drop invalid
3  accept ICMP
4  accept to loopback (CAPsMAN)
5  drop all not coming from LAN
```

No accept rule above the drop except management, and management is explicitly bound
to the LAN interface. The world-reachable surface is gone.

## External verification

Tested from New Zealand against the branch's public address, before and after:

| Port | Before | After |
|---|---|---|
| tcp/443 (SSTP) | **OPEN** | closed |
| tcp/1723 (PPTP) | open | closed |
| tcp/8291 (Winbox) | — | closed |
| tcp/22 (SSH) | — | closed |
| tcp/80 | — | closed |

Testing from inside the same LAN would have proved nothing — the whole point of the
catch-all drop is that LAN traffic is trusted.

## What did not work: disk logging

```
/system/logging/add topics=info,error,warning action=disk
```

The action and rule both existed, flash had 86 MiB free, and events matching those
topics were generated afterwards — yet `log.0.txt` stayed **0 bytes**, confirmed with
`/file/get log.0.txt contents`.

Likely cause: the `disk` rule was added **below** the default `memory` rules. If this
build stops at the first matching rule rather than logging to every match, the memory
rules consume every entry. Test: `/system/logging/move [find action=disk] destination=0`
and generate an event.

Recorded here because a logging setup you believe in but that writes nothing is worse
than none at all — it fails silently during the incident you needed it for.

## Remaining known items

- A disabled WireGuard interface (`NEW ZEALAND CONNECTION`) with no peers, routes or
  references — safe to delete, purely cosmetic.
- The log ring buffer still holds ~3 hours. For retention, either fix disk logging or
  pull `/log/print` on a schedule over an existing management path.
- No remote syslog: the router has no route to any private collector, so a public
  relay (or a scheduled pull) is required.
