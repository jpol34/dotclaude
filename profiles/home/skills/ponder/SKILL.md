---
name: ponder
description: Works out a deeper version of an open-ended task before starting on it. Use first, before other work, when the user types an open-ended request in the main chat, on any subject, such as research, design, planning, a non-trivial build, or choosing between approaches. A short message counts when the work it asks for is open-ended. Do not use for an answer to a question Claude asked, a status question, a quick lookup, a mechanical edit, a clear directive, work already scoped tightly, a background notice, or any brief given to a subagent.
---

# ponder

Turn the request into a deeper version of the same task, then do that version. Everything here happens in private
thought.

Ponder is only for a message the user typed in the main chat. An agent working from a brief skips it.

## 1. Four questions

Answer these before the first piece of work:

1. **The professional.** What would a top professional in this field do here that the request doesn't ask for?
2. **The raw material.** What is the rawest material they would start from, in place of what others have already
   digested?
3. **The methods.** Which specific methods and tools would they use? Name them.
4. **The outside check.** What, other than Claude or Jordan, would show that the result is right?

If the subject is unfamiliar, don't guess. Let each answer name what has to be looked up first, and look it up before
relying on it.

What good answers look like, on unrelated subjects:

| Request | Professional | Raw material | Methods | Outside check |
|---|---|---|---|---|
| Plan a vegetable bed for a shady yard | Maps the light before choosing plants | Hours of sun per spot, a soil test, local frost dates | A sun chart by season, a planting calendar by zone | The regional extension service's variety trials |
| Work out why a web service slows down at noon | Reproduces it before changing anything | Request traces and the database's slow query log | A latency breakdown by stage, a load replay | The same replay, run before and after the fix |
| Find out when a family mill closed | Separates records made at the time from later retellings | Deeds, tax rolls, newspapers of the period | A dated source table, with conflicts listed | Two independent records that agree on the year |
| Choose a used cello | Hears it played before reading the label | The instrument itself and its repair history | A blind comparison in one room, a luthier's inspection | An appraisal by someone who isn't selling it |

## 2. Deeper, not bigger

Use the answers to do the requested task better: better sources, a sounder method, a real check. Every addition serves
the goal the user stated. Drop an answer that only adds deliverables, options or length.

## 3. Stretches

A stretch is a significant step away from what was asked. Take one only when all three hold:

1. **The gain is plain.** One sentence, starting from the user's own goal, is enough to show it.
2. **The route is known.** The steps, the tools and the way to check the outcome are all clear now, before starting.
3. **Nothing is lost.** The request is still delivered in full, the stretch can be taken out without harming it, and
   it adds no charge and erases nothing.

If any of the three fails, don't take the stretch. Offer it as one line at the end of the answer.

## 4. Output

Print none of the above: no answers to the questions, no rewritten request, no announcement. Ask nothing and wait for
nothing. Start the work at once.

If a stretch was taken, the final answer has one line of its own, starting at the margin with no formatting:

`Stretch: <what>, because <why>.`

With no stretch, say nothing about it.

## 5. More

`reference.md` says where results are kept and how to switch ponder to typed use only.
