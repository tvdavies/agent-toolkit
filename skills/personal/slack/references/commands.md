## Commands Reference

### Profile
```bash
slack.sh profile
```
Shows current authenticated user and team.

### List Channels
```bash
slack.sh channels                              # public + private
slack.sh channels public_channel               # public only
slack.sh channels im                           # DMs only
slack.sh channels public_channel,private_channel,im,mpim  # all types
```
Output: `channel_id  name  type  members:N`

### Read Channel History
```bash
slack.sh history <channel_id> [limit]
```
Default limit: 20. Output: `timestamp | user_id | message_text`

### Read Thread
```bash
slack.sh thread <channel_id> <thread_ts>
```
Output: `timestamp | user_id | message_text`

### Send Message
```bash
slack.sh send <channel_id> "message text"
slack.sh send <channel_id> "reply text" <thread_ts>   # reply in thread

# Preferred for multiline messages/replies. The '-' means read message text from stdin.
slack.sh send <channel_id> - <<'EOF'
First line

Second paragraph
EOF

slack.sh send <channel_id> - <thread_ts> <<'EOF'
Thread reply first line

Thread reply second paragraph
EOF
```
Returns `{ok, channel, ts}` on success.

### Search Messages
```bash
slack.sh search "query string" [count]
```
Default count: 20. Output: `channel_name | timestamp | username | text`

### Users
```bash
slack.sh users                 # list all users
slack.sh users "query"         # search by name/email
```
Output: `user_id  username  real_name  email`

### Edit a Message
```bash
slack.sh edit <channel_id> <message_ts> "new text"

# Preferred for multiline edits. The '-' means read replacement text from stdin.
slack.sh edit <channel_id> <message_ts> - <<'EOF'
First line

Second paragraph
EOF
```
Edits an existing message. Can only edit messages sent by the authenticated user.

### Delete a Message
```bash
slack.sh delete <channel_id> <message_ts>
```
Deletes a message. Can only delete messages sent by the authenticated user.

### React to a Message
```bash
slack.sh react <channel_id> <message_ts> <emoji_name>
```
Adds an emoji reaction. Emoji name can be with or without colons (`:thumbsup:` or `thumbsup`).

### Remove a Reaction
```bash
slack.sh unreact <channel_id> <message_ts> <emoji_name>
```
Removes an emoji reaction. Emoji name can be with or without colons.

### Read Reactions
```bash
slack.sh reactions <channel_id> <message_ts>
```
Returns the message's reactions as JSON: `[{name, count, users: [user_id]}]`, or `[]` when there are none. Skin tone variants (`+1::skin-tone-3`) are folded back to the base name, so match on `name` alone. Use this to check whether a specific person reacted — resolve the user IDs in `users` with `userinfo` rather than assuming who they are.

### User Info by ID
```bash
slack.sh userinfo <user_id>
```
Looks up a single user by their ID (e.g. `U06CW5QR7LK`). Returns: `user_id  username  real_name  email  title`. Useful for resolving user IDs seen in message history.

### Mark as Read
```bash
slack.sh mark <channel_id>          # mark all as read
slack.sh mark <channel_id> <ts>     # mark up to specific message
```

### User Groups
```bash
slack.sh groups
```
Output: `group_id  @handle  name  users:N`

### Unreads
```bash
slack.sh unreads                                # all channel types
slack.sh unreads im                             # DM unreads only
slack.sh unreads public_channel,private_channel # channel unreads only
```
Shows channels with unread messages and their content.

### Resolve Names
```bash
slack.sh resolve "#general"        # channel name to ID
slack.sh resolve "@username"       # username to DM channel ID
slack.sh resolve "C0123456789"     # passthrough if already an ID
```

## Common Workflows

### Check what's new
```bash
slack.sh unreads
```

### Read a specific channel
```bash
CH=$(slack.sh resolve "#engineering")
slack.sh history "$CH" 30
```

### Reply in a thread
```bash
slack.sh send C0123456789 "Thanks for the update!" 1234567890.123456
```

### Find a user and DM them
```bash
slack.sh users "alice"
DM=$(slack.sh resolve "@alice")
slack.sh send "$DM" "Hey, quick question about the PR"
```

### Posting a bulleted list

`slack.sh send` and `slack.sh edit` convert `- ` (or `* `) and `1. ` lines into a real
Slack `rich_text_list`. Write plain markdown-style lines and let the script do it:

```bash
slack.sh send C0123456789 - 1234567890.123456 <<'EOF2'
That gets us what we want:
- first point, with `code` and https://links intact
- second point
Next paragraph, straight after the last bullet.
EOF2
```

Rules that matter:

- never type a literal `•` yourself, the converter adds the list structure
- no blank line before the first bullet or after the last one; the converter adds the
  single newline Slack's own editor uses, which is what gives correct spacing
- indent two spaces for a nested list, `1.` / `2.` for an ordered one
- messages with no list are sent as plain text exactly as before, so normal mrkdwn
  (backticks, `<@U123>`, `<url|label>`) still works untouched
- `--plain` skips conversion entirely: `slack.sh send --plain <channel> <text>`

Because blocks bypass mrkdwn, the converter re-encodes inline markup itself: backticks,
bare and `<url|label>` links, `<@user>` / `<#channel>` mentions, `:emoji:`, `*bold*` and
`_italic_`. Word-boundary rules mean `send_user_message` is left alone rather than
italicised. Conversion failures fall back to plain text rather than dropping the message.

### Search and read context
```bash
slack.sh search "deployment issue"
# Then read the thread for context:
slack.sh thread C0123456789 1234567890.123456
```
