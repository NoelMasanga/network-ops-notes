# Reaching two branch networks with no inbound services

Two MikroTik sites. Site A is local. Site B is 12,000 km away with nobody on the
ground and a production router that cannot be rebooted on a whim. Goal: manage both
routers and the devices behind them, with **zero inbound management ports**, and
without requiring a site visit for routine work.

## The options, and why the obvious one fails

| Approach | Works at a CGNAT/dynamic site | Site visit needed | Verdict |
|---|---|---|---|
| Port-forward Winbox/SSH | only with a static IP | no | Rejected — inbound management port on a production router |
| Tailscale **container** on the router | yes | **yes** — `device-mode` must be confirmed by pressing the reset/mode button within 5 minutes | Rejected for the remote site |
| Always-on host at the site as a **subnet router** | yes | no (if the host already exists) | **Used** |
| WireGuard from router → hub with a public endpoint | yes | no | Fallback / second path |

The container option reads best on paper and fails the real constraint: RouterOS
refuses to enable containers without a physical confirmation at the device.

## What was actually built

An always-on Windows host at the remote site became a Tailscale subnet router for the
branch LAN. The router itself was never changed for reachability.

1. **Enable forwarding on the host.** Windows does not route by default:

   ```powershell
   reg add "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters" /v IPEnableRouter /t REG_DWORD /d 1 /f
   ```

   A reboot is the documented way to apply it. On a machine you cannot reboot casually,
   starting the Routing and Remote Access service applies it live:

   ```powershell
   sc config RemoteAccess start= demand
   net start RemoteAccess
   ```

2. **Advertise the branch LAN** with the Tailscale client and approve the route in the
   admin console. Advertising alone routes nothing:
   `advertise` → `approve` (console) → `accept` on every consumer.

3. **Consumers must accept routes.** On Windows that is the `RouteAll` preference;
   on Linux `tailscale set --accept-routes`. A node that advertises a subnet does not
   automatically consume anyone else's.

## Verification that actually proves something

- Peer `PrimaryRoutes` shows the **approved** route — `null` means nothing is approved
  regardless of what the node claims to advertise.
- The consuming client shows a route via the tailnet gateway.
- `traceroute` from the far side: first hop must be the **subnet router**, not the local
  gateway. If hop 1 is the LAN gateway, packets left for the internet and nothing is routed.
- Application-level check against a host behind the route (`TCP 443`, SSH banner), not
  just ICMP.

Measured end-to-end RTT between the two countries: ~600 ms. That is physics, not
misconfiguration — worth stating before someone "optimises" it.

## Traps found the hard way

**Loopback lies about firewalls.** Scanning a Windows host *from itself* sends traffic
over the loopback interface, bypassing Windows Firewall. Ports 139 and 5357 appeared
open and were not. An external vantage point is part of the evidence, not a nicety.

**Windows OpenSSH keys are ignored silently in two cases:** the key is in the user
profile but the account is an Administrator (it reads
`C:\ProgramData\ssh\administrators_authorized_keys` instead), or that file still
inherits its ACLs. Both look exactly like a wrong key.

**Tailscale SSH cannot serve Windows.** The server component is Linux and macOS only;
a Windows host needs its own OpenSSH server plus a key.

**A LAN advertised to a tailnet is handed to every node.** A subnet route without an
ACL exposes that entire subnet to every device ever enrolled — phones included. Scope
it explicitly, and remember that grants are an allow-list: adding one rule replaces
the default, so keep a broad member-to-member grant first.

**SNAT ambiguity breaks address allowlists.** A subnet router may forward with the
original `100.x` source or SNAT to its own LAN IP depending on platform. Narrowing a
management allowlist to the LAN before seeing a login in the logs will lock you out.

## Hardening the remote router without touching its routing

Everything applied was additive, so a mistake degrades management rather than the site:

- A custom user group `read,ssh` — deliberately **not** the built-in `read` group,
  which includes `reboot` and `sensitive`.
- SSH public key attached; RouterOS then refuses password auth for that user.
- SSH bound to the LAN plus the tailnet address range (`address=` on the service).
- telnet, ftp, www and api disabled — none are needed to manage a router.
- Back To Home disabled after finding it had joined the `LAN` interface list
  (see [`posts/routeros-back-to-home-lan-trust.md`](../posts/routeros-back-to-home-lan-trust.md)).

The one genuinely risky operation, filtering SSH on the relay host, was applied with a
**self-removing rollback**:

```
systemd-run --on-active=600 iptables -D INPUT -p tcp --dport 22 -j DROP
```

then verified from an external vantage point in another country and the timer cancelled.
Testing from the same network would have proved nothing.

## What not to do

- Do not probe or log into devices you do not own, even if you own the router in front
  of them. Where the estate was third-party equipment, the inventory was produced from
  the router's own tables (ARP, DHCP leases, simple queues, bridge host table) — no
  packets sent, and better coverage because it includes devices that were offline.
- Do not put a management platform's address in as a private IP that devices will store
  permanently. Provision against a name you control, with a certificate that validates.
