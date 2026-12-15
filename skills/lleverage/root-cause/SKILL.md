---
name: root-cause
description: Compatibility entry for older Lleverage root-cause requests. Use the repository's investigate skill for new work.
---

# Read-only investigation

Follow `investigate` from the Lleverage repository. If it isn't in the skill
catalogue, read `.agents/skills/investigate/SKILL.md` in the relevant Lleverage
checkout or `${LLEVERAGE_REPO:-$HOME/dev/lleverage-ai/lleverage}`. Use its sibling
skills relative to that checkout. Do not edit tickets, code or production state.

If no checkout has the guide, report that gap. Capture the precise symptom,
tenant, IDs and UTC window. Correlate scoped read-only evidence with the
deployed code, a working example and rollout history. Report impact, earliest
observation, existing fixes and confidence. Avoid attributing a regression
without matching chronology and mechanism. Leave changes to the caller.
