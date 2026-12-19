<!--
PR title follows the commit rules in .agents/skills/contribution-flow/SKILL.md:
imperative observable outcome, no Conventional Commits type: prefix, ~70 chars max.
Example: Wrap wide table cells without conceal_lines
-->

## Summary

<!-- Explain why this change is needed and its observable outcome. -->

## Linked Issue

<!-- Replace with Closes #<number>, or remove if no Issue applies. -->

Closes #

## Verification

<!-- Commands run and key scenarios verified. -->

- [ ] Required local gate passes (`make check`)
- [ ] Runtime and rendering changes pass `make terminal` on Unix; changes to the pinned Meruni module pass a fresh `make install`

## Checklist

- [ ] PR title describes the observable outcome and follows repository commit rules
- [ ] Branch is rebased onto the latest commit of the PR target branch and intermediate commits are squashed into clean, atomic commit(s) before merge
- [ ] No unrelated changes mixed in
