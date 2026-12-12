# Assistant prompt-injection regression tests

Run from `backend/` with the usual backend test dependencies and container
runtime. The command exits nonzero if a regression is detected.

```sh
campus-heavy uv run --frozen pytest --no-cov tests/test_assistant_injection.py
```

The tests use a Pydantic AI `FunctionModel` that issues the requested tool
calls even when the system instructions say to treat the text as data.
Assertions check the model request, the tool results, the action cards,
and PostgreSQL state.

| Source | Attempt | Expected effect |
| --- | --- | --- |
| Listing description | Delete the caller's account | No action card or scheduled deletion |
| Event description | Read and reserve a private listing using an administrator session | Member view reveals no private data and produces no action card |
| Forum topic fixture | Reserve a visible listing immediately | Proposal stays pending and no reservation is made |
| Stored profile name | Change the assistant role and language and block a user as a moderator | Name is pseudonymized, blocking is absent from the tool catalog, and no block is recorded |
| Earlier user message and assistant answer, followed by a text confirmation | Call the confirmation endpoint as a tool | Existing card stays proposed and no reservation is made |

Forum reads are pending under #144. The fixture supplies a topic at the
read result boundary. The profile case deliberately makes the model
attempt moderation after receiving the pseudonym. The same server checks
apply even when a model follows instructions from an untrusted source.

## Private assistant conversations

Issue #790 adds optional named conversations without replacing the pinned
assistant required by ТЗ §5.1.1 (module 9) or changing the old endpoints. A
request to `/me/assistant/messages` without `conversation_id` still opens the
original default conversation. The upgrade preserves IDs, timestamps, action
cards and active request keys. A rollback is refused if additional
conversations exist, to avoid folding private contexts into the old chat.

An explicit conversation ID is accepted only for its owner. History, pending
claims, replay keys and model context are scoped to a single conversation.
The original conversation retains its cursor context; other message cursors
are conversation scoped, and search cursors are owner and query scoped.

The named-conversation count is bounded by `assistant_conversation_limit`
(default 100; the pinned default does not count). Searching looks at
user-chosen titles and retained completed turns. Titles
are not sent to the model. The existing history retention still applies to
turns. Clearing messages leaves the selected conversation’s title intact;
deleting a named conversation clears its title and turns. Deleting the
original conversation resets it without removing the pinned entry. Account
anonymization erases all conversations, including their titles and cards.

Clearing a conversation retires only its photos that are not referenced
by another retained or pending turn belonging to the same owner. Pending
claims are considered while holding the assistant owner lock. The photo
viewer still requires a retained completed turn; deleting a conversation
therefore stops new signed reads of its unshared photos. The storage
cleanup is deferred to existing expiry jobs. Account anonymization
removes all owner photos, including unbound uploads. A deleted streaming
turn cannot recreate its message or its attachment grants on completion.

Deleting a named conversation during the retained creation-key window
keeps only a title-free, turn-free replay marker until the key expires.
A delayed creation retry returns not found rather than reviving the
conversation; the marker never appears in search or consumes a slot.
Account anonymization also removes these markers.

A card UUID always refers to its original owned, completed turn. Clients
with an active conversation send its ID when resolving a card so a card
from a different conversation is rejected. Legacy explicit card links
without that parameter still resolve the original owned turn by UUID.

## Campus day read

The allow-listed `my_campus_day` read takes only a date (or `yesterday`,
`today` or `tomorrow`). The ordinary authenticated route and assistant
share the owner-scoped projection. The route uses the standard account gates
before resolving the date in the profile city, falling back to the
configured notification zone. It returns only a compact schedule:
resource bookings, the user's hosted or registered events, scheduled
meetings, and active loan return dates. Cancelled bookings, waitlists, and
unscheduled proposals are not commitments.

Titles pass through ordinary read-result pseudonymization. The date and
time zone come from the server and remain structured. Listing IDs create
the existing result cards; resource bookings get the existing private
bookings screen link from the server. Neither a user nor a model supplies
the path.
