# RouterOS: Back To Home puts your router's cloud VPN inside the LAN trust boundary

**Applies to:** RouterOS 7.x with Back To Home enabled (`/ip/cloud`)
**Severity:** high if you rely on `in-interface-list=!LAN` as your WAN boundary

## The finding

Enabling Back To Home creates a WireGuard interface and **adds it to the `LAN`
interface list dynamically**:

```
/ip/cloud/print
  back-to-home-vpn: enabled
  vpn-interface: back-to-home-vpn

/interface/list/member/print where list=LAN
0    ;;; defconf
     list=LAN interface=bridge dynamic=no
1  D list=LAN interface=back-to-home-vpn dynamic=yes
```

On a stock MikroTik configuration the input chain ends with:

```
/ip/firewall/filter/print where chain=input
...
 9   ;;; defconf: drop all not coming from LAN
     chain=input action=drop in-interface-list=!LAN
10   ;;; NEW ZEALAND WINBOX
     chain=input action=accept protocol=tcp dst-port=8291
```

That rule treats **anything arriving on an interface in the `LAN` list as trusted**.
Because Back To Home adds itself to that list, every user admitted through MikroTik's
cloud-brokered relay inherits LAN-level trust: Winbox on 8291, WebFig, DNS, the lot.

The relay is operated by a third party, reachable from the internet, and in our case
routed through a European relay with ~230 ms RTT. None of that matters to the firewall
— it sees an interface in the `LAN` list.

## Why it is easy to miss

- `/interface/list/member/print` shows it as `dynamic=yes`, so it does not look like
  something you configured.
- Deleting the list member does not help: RouterOS re-adds it while the feature is on.
- The interface name (`back-to-home-vpn`) never appears in the firewall ruleset, so
  searching your rules for it finds nothing. Only the *list membership* carries the trust.

## Check it

```
/ip/cloud/print
/interface/list/member/print where list=LAN
/ip/firewall/filter/print where chain=input
```

If item 2 lists `back-to-home-vpn` and item 3 contains a `drop ... in-interface-list=!LAN`
rule, the cloud VPN is inside your trust boundary.

## Fix

If you do not use Back To Home, disable the feature — that is the only durable fix:

```
/ip/cloud/set back-to-home-vpn=disabled
```

Verify:

```
/ip/cloud/print                              # back-to-home-vpn: revoked-and-disabled
/interface/list/member/print where list=LAN  # only bridge remains
/ip/firewall/filter/print where chain=input  # its UDP accept rule is gone
```

If you *do* use it, do not rely on the LAN list at all. Make the boundary explicit
instead of emergent — match on source addresses rather than an interface list that
other features can write to:

```
/ip/firewall/filter/add chain=input action=accept src-address=192.168.88.0/24 \
  protocol=tcp dst-port=8291 place-before=<index of the LAN drop>
```

and add an explicit early drop for the tunnel interface.

## Related observation on the same box

The Winbox accept rule sat **below** the catch-all drop. It worked only because LAN
traffic is not dropped by rule 9 and then falls through to rule 10. Any rule inserted
above 9 silently changes what is reachable. If you write a firewall, put accepts above
the drop and make the intent visible; ordering by accident is how production routers
get opened by a future change nobody tested.

## Tested on

RouterOS 7.25.2, hAP ac³ (ARM), default configuration plus Back To Home enabled.
