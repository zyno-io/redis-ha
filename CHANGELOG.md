# Changelog

## 0.4.3

Allow the TLS CA bundle to come from a separate Secret for Redis, Sentinel,
upgrade hooks, and metrics. The existing single-Secret configuration remains
the default.

Configure headless Service annotations and Pod labels while preserving the
StatefulSet selector.

## 0.4.2

Recheck health after Sentinel disconnects a Redis client during a role change.
The checker reconnects once in the same poll and evaluates the current health
requirements before publishing a result.

## 0.4.0

Add an optional single-member persistent cross-site follower. It starts
read-only against its configured upstream, stays ineligible for election,
and retries replication after the upstream returns. The default
three-member Sentinel profile keeps its existing behavior.

## 0.3.2

Build runtime ACLs in private temporary files and atomically replace existing
copies with owner-only permissions. Read-only external ACL mounts and retained
runtime files no longer prevent Redis container restarts. Preserve source ACLs,
bootstrap behavior and data while testing container restart and former-primary
rejoin with bootstrap disabled.

## 0.2.2

Add optional independent native Sentinel exporters, including actual CKQUORUM
metrics with configuration metrics disabled. Enabling them preserves the Redis
Pod template. Extend healthy transport preparation to support numeric replies
for a controlled downgrade, reconnecting replicas and refreshing voter discovery
before restoring the earlier startup. Add disposable Kubernetes adoption,
downgrade/re-upgrade, delayed-volume, DNS-restoration and election-epoch checks
to the required release workflow. Controlled downgrade preparation includes a
synchronized native handoff and container restart; its failure test verifies
that an uncertain paused writer is stopped before the pause could expire.

## 0.2.1

Pin the advertised replica port to 6379 while the local TCP listener is disabled
for private persistence loading. An early replication handshake must not cause
the primary or Sentinel to learn port zero. Add a regression that holds the
private loading window open while inspecting the primary and Sentinel inventory.

## 0.2.0

Initial standalone chart, recovery lifecycle, migration and maintenance suites,
and shared chart-release integration. Superseded by 0.2.1 because repeat CI
exposed the transient port-announcement race described above. Published archives
remain immutable.
