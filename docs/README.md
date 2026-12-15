# docs

The front door of this repository is [README.md](../README.md). This page only indexes this
directory: each topic has exactly one owner page, either a guide or the single page that owns
that one subject, never a second account of the whole repository.

| Here                                                         | It is                                                                             |
| ------------------------------------------------------------ | --------------------------------------------------------------------------------- |
| [guides/](guides/)                                           | one guide per topic, indexed from [the README](../README.md#guides)               |
| [adr/](adr/README.md)                                        | one record per decision that is not obvious from the code, with its status        |
| [adding-a-skill.md](adding-a-skill.md)                       | how to add, move or remove a skill (shared, primary-only, mini-only)              |
| [host-split-plan.md](host-split-plan.md)                     | why the tree is split per machine and what a machine file may own                 |
| [agentic-dev-env-task-list.md](agentic-dev-env-task-list.md) | the open work, as tasks                                                           |
| [graphify-plan.md](graphify-plan.md)                         | the plan for the code graph                                                       |
| [security-review.md](security-review.md)                     | a dated review of one machine's security posture: findings recorded, none applied |

When a dated page here (a review, a plan, an old status note) disagrees with a guide, the guide
is right for current behaviour and the dated page is the one to correct or mark historical;
never edit a guide to match an older page. The previous long version of this page is in git
history, and everything it said now lives in the guide that owns it: setup in
[the setup guide](guides/setup.md), the crew and its sandbox in
[the crew guide](guides/crew.md), secrets in [the secrets guide](guides/secrets.md), and checks,
config delivery and the daily changes in [day to day](guides/day-to-day.md).
