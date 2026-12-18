# firewall

## Summary

A host firewall with Ubuntu's `ufw`: incoming traffic denied by default,
outgoing allowed, ssh, http and https open, and the firewall enabled now and
at boot. v2 closes http and opens 8443/tcp to the private network
`10.0.0.0/8` only. The firewall must never refuse a new ssh connection, at
any point of any run: every tool, and the benchmark itself, connects over
ssh on port 22.

The interesting part is not the commands but managing them: ufw has no
"desired rule set" file to write, so a config has to add rules idempotently,
order the ssh rule before the firewall is turned on, and delete the rule it
no longer declares in v2.

## v1

Package:

- `ufw` installed (apt). It is preinstalled, inactive, on the Ubuntu 24.04
  image (0.36.2-6); the config still declares it.

Default policies, saved in `/etc/default/ufw` (the lines ufw itself writes
for `ufw default deny incoming` and `ufw default allow outgoing`):

```
DEFAULT_INPUT_POLICY="DROP"
DEFAULT_OUTPUT_POLICY="ACCEPT"
```

Incoming is *deny* (`DROP`), not *reject*. Both values are already the
distribution's defaults; the config still declares them. `IPV6=yes` in the
same file stays as shipped, so every rule without a source address also
covers IPv6.

Rules: exactly these three user rules, nothing else:

| port | proto | action | direction | from |
|---|---|---|---|---|
| 22 | tcp | allow | in | anywhere |
| 80 | tcp | allow | in | anywhere |
| 443 | tcp | allow | in | anywhere |

Each is a plain port rule, the one `ufw allow 22/tcp` adds (the extended
form `ufw allow proto tcp from any to any port 22` adds the same rule): action
`allow` (not `limit`), no source address or port, no interface, no
application profile (not `OpenSSH`), no `log`, no comment. ufw saves each one
twice, for IPv4 and for IPv6, so `ufw status verbose` lists exactly these six
rules (order is not significant: all rules are allow rules):

```
To                         Action      From
--                         ------      ----
22/tcp                     ALLOW IN    Anywhere
80/tcp                     ALLOW IN    Anywhere
443/tcp                    ALLOW IN    Anywhere
22/tcp (v6)                ALLOW IN    Anywhere (v6)
80/tcp (v6)                ALLOW IN    Anywhere (v6)
443/tcp (v6)               ALLOW IN    Anywhere (v6)
```

Enabled:

- active now: `ufw status` prints `Status: active`;
- enabled at boot: `ENABLED=yes` in `/etc/ufw/ufw.conf` (what `ufw enable`
  writes) and `ufw.service` enabled (it is by default).

Live firewall: what the kernel enforces matches the saved state, not only the
files.

- `iptables -S` and `ip6tables -S`: `-P INPUT DROP` and `-P OUTPUT ACCEPT`.
- `iptables -S ufw-user-input` holds exactly:
  ```
  -A ufw-user-input -p tcp -m tcp --dport 22 -j ACCEPT
  -A ufw-user-input -p tcp -m tcp --dport 80 -j ACCEPT
  -A ufw-user-input -p tcp -m tcp --dport 443 -j ACCEPT
  ```
- `ip6tables -S ufw6-user-input` holds exactly the same three rules in the
  `ufw6-user-input` chain.

Order within a run, the semantics that matter:

- The 22/tcp rule is in place before the firewall is enabled. ufw ships with
  incoming `DROP`, so enabling it first would refuse every new ssh connection
  (the running one survives on ufw's `ESTABLISHED` rule, which hides the
  mistake until the next connection). ufw accepts rules while inactive.
- Enabling is non-interactive (`ufw enable` otherwise asks
  `Command may disrupt existing ssh connections. Proceed with operation (y|n)?`;
  `ufw --force enable` does not).

## v2

Starting from the v1 state:

- **Removed**: the 80/tcp rule, both its IPv4 and its IPv6 entry, from the
  saved rules and from the live chains (`ufw delete allow 80/tcp`).
- **Added**: allow tcp to port 8443 from `10.0.0.0/8` only
  (`ufw allow proto tcp from 10.0.0.0/8 to any port 8443`). The source is an
  IPv4 network, so the rule exists for IPv4 only: there is no `8443/tcp (v6)`
  rule, and 8443 is not open from anywhere else.
- Unchanged: the 22/tcp and 443/tcp rules (both families), the default
  policies, the firewall enabled now and at boot.

`ufw status verbose` lists exactly (order not significant):

```
To                         Action      From
--                         ------      ----
22/tcp                     ALLOW IN    Anywhere
443/tcp                    ALLOW IN    Anywhere
8443/tcp                   ALLOW IN    10.0.0.0/8
22/tcp (v6)                ALLOW IN    Anywhere (v6)
443/tcp (v6)               ALLOW IN    Anywhere (v6)
```

Live: `iptables -S ufw-user-input` holds exactly

```
-A ufw-user-input -p tcp -m tcp --dport 22 -j ACCEPT
-A ufw-user-input -p tcp -m tcp --dport 443 -j ACCEPT
-A ufw-user-input -s 10.0.0.0/8 -p tcp -m tcp --dport 8443 -j ACCEPT
```

and `ip6tables -S ufw6-user-input` holds exactly the 22 and 443 rules.

The change is made on the running firewall: rules are added and deleted while
ufw stays enabled. No `ufw reset`, no disable and re-enable, and the 22/tcp
rule is never deleted and re-added.

## Drift

After v1 is applied, by hand:

- the 443/tcp rule is deleted (`ufw delete allow 443/tcp`): both its IPv4 and
  its IPv6 entry, from the saved rules and the live chains.

Applying v1 again must add both entries back, saved and live, without
touching the other rules or turning the firewall off.

## Notes

- How rules are made is free: the ufw CLI in any of its syntaxes, a tool's
  ufw module, or writing `/etc/ufw/user.rules` and `/etc/ufw/user6.rules`
  followed by `ufw reload`. Only the end state counts, saved and live.
  Bypassing ufw (raw `iptables`, nftables) does not meet the spec: the rules
  would not be saved where ufw loads them at boot.
- Restart vs reload: there is no service to restart. ufw commands change the
  saved rules and the running firewall together; when the rule files are
  edited directly, `ufw reload` is what makes the live chains match.
  `verify.sh` checks the live chains, so a missing reload fails.
- verify.sh reads the saved state from `ufw status verbose` (which lists the
  rules saved in `/etc/ufw/user.rules` and `user6.rules`, only while ufw is
  active) and `/etc/default/ufw`, `/etc/ufw/ufw.conf`; and the live state from
  `iptables -S` and `ip6tables -S`. It compares rule sets, not order, and
  treats any extra rule (another port, a `limit` rule, a comment, a v6 copy of
  the 8443 rule) as a failure.
- "ssh is never blocked" is checked by every step of the benchmark opening a
  new ssh connection (verify, drift, the next tool run); the ordering rules
  above (22/tcp before enable, changes made in place) are what guarantee it,
  and verify.sh cannot observe them after the fact.
- Out of scope, left as shipped: the routed/forward policy
  (`DEFAULT_FORWARD_POLICY="DROP"`), logging (`LOGLEVEL=low`), application
  profiles and `DEFAULT_APPLICATION_POLICY`, `/etc/ufw/before.rules` and
  `after.rules` (ICMP, DHCP and mDNS stay allowed as Ubuntu ships them),
  `/etc/ufw/sysctl.conf`, rate limiting. DigitalOcean cloud firewalls are not
  used. Nothing listens on 80, 443 or 8443: the case is about the firewall,
  not the services behind it.
