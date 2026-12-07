# Hand-In Route

The user's own addon, for WoW Forever only (16001). It plans the quickest route to hand in every completed quest, using QuestieDB for the hand-in NPCs and Shortest Path Forever for travel times and the arrow. README.md describes the commands and limits.

- Without QuestieDB nothing can be planned. Without Shortest Path Forever it falls back to straight-line order and a chat list. Keep both fallbacks working.
- **This folder is not a git repo yet.** Run `git init` and make a first commit before relying on it being portable.
- Deploy to `_forever_\Interface\AddOns\HandInRoute`.
