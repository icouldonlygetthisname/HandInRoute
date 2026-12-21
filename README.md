# Hand-In Route

Plans the quickest route to hand in every completed quest in your log on WoW Forever, so you can clear your log and make room for new quests.

It finds who each completed quest is handed in to using QuestieDB. Hand-in NPCs standing together become one stop. Shortest Path Forever then estimates how long each leg takes, counting flights, boats and portals. Hand-In Route puts the stops in the quickest order it finds and starts them as one Shortest Path route, with the arrow and the stops on your map.

## Commands

| Command | What it does |
| --- | --- |
| `/handins` or `/hir` | Lists the stops in chat and starts the route |
| `/handins stop` | Ends the route |

The arrow stays on each stop until every quest there is handed in, then moves to the next. Handing in a quest out of order takes it off its stop too, and the route ends by itself when everything is in.

Talk to the NPC and every quest on the route is handed in for you. If a quest has a choice of rewards, the reward window stays open for you to choose and complete it. Quests that cost money to hand in are also left for you to confirm. `/handins stop` turns this off along with the route, and quests that weren't on the route are never touched.

Run `/handins` again at any time to replan from where you are.

## Needs

- **QuestieDB** for hand-in locations. Without it nothing can be planned.
- **Shortest Path Forever** for travel times and the arrow. Without it the stops are ordered by straight-line distance and only listed in chat.

## Limits

- It only plans for quests that are complete. Quests with no known hand-in location, such as ones that complete themselves, are listed in chat.
- Shortest Path takes up to 64 stops in one route. Any after that are listed, and `/handins` picks them up next time.
- Disable RestedXP (or another guide Shortest Path follows) while you use it, so the guide doesn't take the arrow back.
