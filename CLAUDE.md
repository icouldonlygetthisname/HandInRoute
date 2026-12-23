# Hand-In Route

The user's own addon, for WoW Forever only (16001). It plans the quickest route to hand in every completed quest, using QuestieDB for the hand-in NPCs and Shortest Path Forever for travel times and the arrow. README.md describes the commands and limits.

- Without QuestieDB nothing can be planned. Without Shortest Path Forever it falls back to straight-line order and a chat list. Keep both fallbacks working.
- Auto hand-in covers every completed quest in the log and must not depend on the route. 0.3.0 tied it to the quests planned by `/handins`, which are only in memory, so a `/reload` silently switched it off. The user picks the reward whenever there is more than one choice.
- `GetNumQuestChoices()` can reportedly still be 0 just after QUEST_COMPLETE (OneForAll's changelog comments record a lost reward choice). `RewardChoices` also asks the quest log; don't drop that check.
- Deploy to `_forever_\Interface\AddOns\HandInRoute`.
