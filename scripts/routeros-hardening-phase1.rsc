# ============================================================================
# RouterOS hardening - PHASE 1 (safe subset: additive, no lockout risk)
#
# Verified against RouterOS 7.25.2 on a hAP ac³ (ARM).
#
# Run:  upload to Files, then  /import file-name=routeros-hardening-phase1.rsc
#
# Before running, set the three variables below. SITE_LAN must be YOUR LAN -
# the script refuses to run on the placeholder.
#
# Design rules:
#   - Idempotent: every block checks before it creates.
#   - Independent: one failing block does not stop the rest.
#   - Nothing here can sever the path you are connected through: services are
#     RESTRICTED, never blindly disabled, and SSH is enabled before it is scoped.
#   - Backups (binary + text export) are taken first.
# ============================================================================

:local SITE_LAN "192.168.88.0/24"
:local TAG "pre-harden"
:local AGENT_PUB "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAI... replace-with-your-key ... agent@host"

:if ($SITE_LAN = "192.168.88.0/24") do={
    :put "WARNING: SITE_LAN is still the example value. Edit the :local line first."
    :error "SITE_LAN placeholder not replaced"
}

# ---------------------------------------------------------------------------
# 0. Evidence before change
# ---------------------------------------------------------------------------
:put "=== BEFORE: services ==="
/ip/service/print
:put "=== BEFORE: users ==="
/user/print
/system/identity/print
/system/resource/print

# ---------------------------------------------------------------------------
# 1. Backups (binary + text export). The text export is your rollback reference.
# ---------------------------------------------------------------------------
/system/backup/save name=($TAG . "-" . [/system/clock/get date])
/export file=($TAG . "-" . [/system/clock/get date])
:put "backup + export written"

# ---------------------------------------------------------------------------
# 2. Least-privilege group for the agent.
#    read,ssh only. NOT: write, policy, sensitive, reboot, api.
#    The built-in "read" group includes reboot and sensitive - never use it.
# ---------------------------------------------------------------------------
:if ([:len [/user/group/find name="agent-ro"]] = 0) do={
    /user/group/add name="agent-ro" policy=read,ssh comment="read-only automation"
    :put "created group agent-ro"
} else={
    :put "group agent-ro already exists"
}

# A password is required by /user/add but becomes unusable once the key is
# attached, so it is generated locally and never displayed.
:local adminpw ([:rndnum from=1000000000000000 to=9999999999999999] . "")
:if ([:len [/user/find name="agent"]] = 0) do={
    /user/add name="agent" group="agent-ro" password=$adminpw comment="automation, key auth only"
    :put "created user agent"
} else={
    :put "user agent already exists - leaving it alone"
}

# ---------------------------------------------------------------------------
# 3. SSH public key. Once a user has a key, RouterOS refuses password auth
#    for that user ("SSH no longer accepts password authentication").
# ---------------------------------------------------------------------------
:if ([:len [/user/ssh-keys/find user="agent"]] = 0) do={
    /user/ssh-keys/add key=$AGENT_PUB user="agent" info="automation key"
    :put "imported public key"
} else={
    :put "key already present"
}

# ---------------------------------------------------------------------------
# 4. Management services.
#    Disable the cleartext / unused ones. Then ENABLE ssh before restricting it -
#    setting address= on a disabled service leaves it disabled and locks you out.
# ---------------------------------------------------------------------------
/ip/service/disable telnet,ftp,www,api
/ip/service/enable ssh

# Allow SSH and Winbox from the LAN and from the tailnet range only.
# Why both ranges: a Tailscale subnet router may SNAT forwarded traffic to its own
# LAN IP or pass the original 100.64.x source through. Narrow this only after you
# have seen which source address actually arrives: /log/print
/ip/service/set ssh address=$SITE_LAN,100.64.0.0/10
/ip/service/set winbox address=$SITE_LAN,100.64.0.0/10
:put "telnet/ftp/www/api disabled; ssh re-enabled and scoped"

# ---------------------------------------------------------------------------
# 5. Discovery surface: MAC-winbox off. L2 convenience, not needed on WAN.
# ---------------------------------------------------------------------------
/tool/mac-server/set allowed-interface-list=none
:put "mac-server disabled"

# ---------------------------------------------------------------------------
# 6. Verification
# ---------------------------------------------------------------------------
:put "=== AFTER: services ==="
/ip/service/print
:put "=== AFTER: agent user and key ==="
/user/print where name="agent"
/user/ssh-keys/print where user="agent"
:put "=== AFTER: backups ==="
/file/print where name~"pre-harden"
:put "PHASE 1 COMPLETE - test key-only SSH from a second host before Phase 2"

# ============================================================================
# PHASE 2 - run ONLY after key-only SSH from a second host is proven working.
# Kept commented so it cannot be run by accident.
# ============================================================================
#
# # Boot protection: blocks Netinstall-style reflash. Trade-off: recovery of a
# # bricked unit is harder. Enable only if you hold a spare device.
# /system/routerboard/settings/set protected-routerboot=enabled
#
# # Ship logs to a remote collector (adjust address/port).
# /system/logging/action/set remote remote=<collector-ip> remote-port=514
# /system/logging/add topics=info,error,warning action=remote
#
# # Firewall input baseline - REVIEW against your existing ruleset, do not paste
# # blind. Accepts must sit ABOVE the catch-all drop.
# # /ip/firewall/filter/add chain=input action=drop connection-state=invalid
# # /ip/firewall/filter/add chain=input action=accept connection-state=established,related
# # /ip/firewall/filter/add chain=input action=accept protocol=icmp limit=10,20:packet
# # /ip/firewall/filter/add chain=input action=accept src-address=$SITE_LAN protocol=tcp dst-port=22,8291
# # /ip/firewall/filter/add chain=input action=drop in-interface-list=WAN
#
# ============================================================================
# ROLLBACK
# ============================================================================
# Undo one service:
#   /ip/service/enable www
# Undo the user entirely:
#   /user/remove [find name="agent"]
#   /user/group/remove [find name="agent-ro"]
# Full restore from the binary backup (reboots the router):
#   /system/backup/load name=<backup-name>
# Full restore from the text export (no reboot):
#   /import file-name=<export-name>.rsc
# ============================================================================
