# ============================================================================
# RouterOS hardening - PHASE 2 (service reduction)
#
# Verified end state on RouterOS 7.25.2 (hAP ac³, ARM). Run AFTER phase 1.
#
# USE SAFE MODE. This removes firewall rules and disables services. Enter safe
# mode first (Winbox terminal: Ctrl+X) so that a lost session reverts
# everything automatically, then exit with Ctrl+X again to keep the changes.
#
# Prerequisite check before running - confirm nothing uses these:
#   /ppp/secret/print            (any ENABLED secrets?)
#   /ppp/active/print            (anyone connected?)
#   /ip/ipsec/peer/print         (static peers? dynamic l2tp peer disappears)
#
# Set SITE_LAN below. The script refuses to run on the placeholder.
# ============================================================================

:local SITE_LAN "192.168.88.0/24"

:if ($SITE_LAN = "192.168.88.0/24") do={
    :put "WARNING: SITE_LAN is still the example value. Edit the :local line first."
    :error "SITE_LAN placeholder not replaced"
}

# ---------------------------------------------------------------------------
# 0. Evidence before change
# ---------------------------------------------------------------------------
:put "=== BEFORE: input chain ==="
/ip/firewall/filter/print where chain=input
:put "=== BEFORE: active PPP sessions ==="
/ppp/active/print
:put "=== BEFORE: servers ==="
/interface/pptp-server/server/print
/interface/l2tp-server/server/print
/interface/sstp-server/server/print

# ---------------------------------------------------------------------------
# 1. Backups
# ---------------------------------------------------------------------------
/system/backup/save name=("pre-services-" . [/system/clock/get date])
/export file=("pre-services-" . [/system/clock/get date])
:put "backup + export written"

# ---------------------------------------------------------------------------
# 2. Disable the legacy VPN servers.
#    PPTP: broken crypto. L2TP/SSTP: only meaningful with an enabled PPP secret.
# ---------------------------------------------------------------------------
/interface/pptp-server/server/set enabled=no
/interface/l2tp-server/server/set enabled=no
/interface/sstp-server/server/set enabled=no
:put "pptp / l2tp / sstp servers disabled"

# ---------------------------------------------------------------------------
# 3. Remove the accept rules that sat above the catch-all drop.
#    Removing them means this traffic falls through to "drop all not coming
#    from LAN", which is the intended boundary.
# ---------------------------------------------------------------------------
:foreach comment in={"allow IPsec NAT";"allow IKE";"allow l2tp";"allow pptp";"allow sstp"} do={
    :if ([:len [/ip/firewall/filter/find comment=$comment]] > 0) do={
        /ip/firewall/filter/remove [find comment=$comment]
        :put ("removed rule: " . $comment)
    } else={
        :put ("no rule found: " . $comment)
    }
}

# ---------------------------------------------------------------------------
# 4. Make the management accept explicit: scope it to the LAN interface and
#    place it ABOVE the catch-all drop so it does not depend on fall-through.
# ---------------------------------------------------------------------------
:local wb [/ip/firewall/filter/find where chain=input and dst-port=8291]
:if ([:len $wb] > 0) do={
    /ip/firewall/filter/set $wb in-interface-list=LAN
    # place it immediately before the "drop all not coming from LAN" rule
    :local dropIdx [/ip/firewall/filter/find where chain=input and action=drop and in-interface-list="!LAN"]
    :if ([:len $dropIdx] > 0) do={
        /ip/firewall/filter/move $wb destination=[pick $dropIdx 0]
        :put "winbox accept moved above the drop and scoped to LAN"
    }
} else={
    :put "no dst-port=8291 accept rule found - nothing to reorder"
}

# ---------------------------------------------------------------------------
# 5. Verification
# ---------------------------------------------------------------------------
:put "=== AFTER: input chain ==="
/ip/firewall/filter/print where chain=input
:put "=== AFTER: servers ==="
/interface/pptp-server/server/print
/interface/l2tp-server/server/print
/interface/sstp-server/server/print
:put "PHASE 2 COMPLETE - exit safe mode with Ctrl+X, then test from OUTSIDE the LAN"

# ============================================================================
# ROLLBACK
# ============================================================================
# In safe mode: just let the session drop, or press Ctrl+X to revert.
# After committing, either re-enable what you need:
#   /interface/sstp-server/server/set enabled=yes
# or restore the export/binary backup taken in step 1.
#
# Re-adding a single rule, e.g. SSTP on 443, is a one-liner - but do not
# re-expose these unless a client actually requires them.
# ============================================================================
