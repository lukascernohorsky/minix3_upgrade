# Optional MINIX diagnostic tracing roadmap

Goal: provide lightweight, developer-oriented diagnostic tracing with
DTrace-like usability, while retaining the MINIX microkernel and user-space
driver model. This is a staged proposal, not an implemented tracing system.

## Scope and license

Prefer an original BSD-2-Clause implementation or independently reviewed
permissively licensed components. Before importing anything from NetBSD or
FreeBSD DTrace, inventory the actual files and their licenses, including
CDDL-covered material, and review redistribution compatibility. Do not copy
a protected or incompatible implementation simply because its user-facing
interface is useful.

## Staged implementation and testing

- **T01: Design and offline format.** Define bounded, versioned event
  metadata and ordinary aggregate statistics. Check identical field
  definitions and portable serialization on i386 and amd64. Use only
  synthetic test data initially.
- **T02: Opt-in diagnostics.** A build configuration option defaults to
  off. Disabled builds must not require tracing libraries or start a
  tracing service. Define explicit local administrator authorization,
  data minimization, predictable resource budgets and clear lifecycle.
- **T03: Ordinary event categories.** Prioritize coarse, documented
  scheduling/service lifecycle, IPC timing aggregates without message
  payloads, resource-service restart outcomes, driver operation timings
  and application events. Keep components isolated; do not require
  drivers to run in the kernel.
- **T04: Collection and display.** A bounded local collector and user-space
  summary tooling should remain responsive, preserve normal service
  behavior during overload, and omit secrets, addresses, application data,
  or other unnecessary sensitive content. No arbitrary kernel memory
  access or unrestricted code execution is part of this proposal.
- **T05: Qualification.** Compare builds enabled/disabled on both CPU
  architectures; use ordinary offline regression fixtures, then approved
  local QEMU/bhyve testing and physical hardware qualification. Check
  resource overhead and correct behavior with the diagnostic feature off.

Do not turn this on by default, alter the existing release gate or claim
binary compatibility with DTrace before a separate evidence-based
qualification. Keep the tracing work separate from stability fixes and
review licensing before distribution.
