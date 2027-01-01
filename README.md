# Two-branch network operations notes

Field notes from running a two-site MikroTik estate where one site is 12,000 km away
with **no on-site staff**, plus the self-hosted tooling around it.

Everything here was executed and verified. Addresses and device names are placeholders.

## Contents

| File | What it covers |
|---|---|
| [`posts/routeros-back-to-home-lan-trust.md`](posts/routeros-back-to-home-lan-trust.md) | Back To Home VPN silently joins the `LAN` interface list, inheriting full management trust. Check + fix. |
| [`docs/routeros-hardening-applied-2027-01-01.md`](docs/routeros-hardening-applied-2027-01-01.md) | What was actually changed on a live production router: Back To Home revoked, legacy VPN servers and their accept rules removed, rule ordering fixed — with before/after external verification. |
| [`docs/two-branch-management-plane.md`](docs/two-branch-management-plane.md) | Reaching two branch LANs with no inbound services on either router. Subnet router vs WireGuard hub, and the traps in each. |
| [`scripts/routeros-hardening-phase1.rsc`](scripts/routeros-hardening-phase1.rsc) | Phase 1: least-privilege agent user, key-only SSH, service reduction. Parameterised, idempotent, with rollback notes. |
| [`scripts/routeros-hardening-phase2-services.rsc`](scripts/routeros-hardening-phase2-services.rsc) | Phase 2: disable PPTP/L2TP/SSTP servers, remove the accept rules above the drop, make the management accept explicit. Designed for safe mode. |

## The idea running through all of it

A remote device you cannot physically reach changes every decision. The rule applied
here was: **only make changes that are additive, and always keep a second way in.**

- No inbound management port on either router's WAN.
- Access through a tailnet, with the router's own services bound to the LAN.
- Changes verified from a **third vantage point**, never from the machine being changed.
- Risky packet-filter changes applied with a self-removing rollback timer.

## Licence

MIT for the code and scripts. The prose is free to reuse with attribution.
