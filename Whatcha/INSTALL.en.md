# Set up Whatcha on your computer

Copy the entire prompt below into Codex or Claude Code on a computer you can keep online. Your family may temporarily stop receiving replies while it sleeps.

```text
Please install and verify the Whatcha family service on this computer so I can invite family members from my iPhone and send direct or AI-assisted replies. Perform the setup for me.

Read the family service instructions at https://github.com/openonion/whatcha-android/blob/main/RUNBOOK.md and the admin integration notes at https://github.com/openonion/whatcha-ios/blob/main/BACKLOG.md. Install only the family service. Skip the Android build.

Check the system, ConnectOnion, existing services and ports. Reuse existing components without overwriting identities, pairings or projects. Ask what name to show my family, which notes to share and what tone to use. Start with no private notes and use fictional data until I confirm. Set WHATCHA_SHARED_REM and WHATCHA_REPLY_STYLE_FILE separately for this setup. Never fall back to my private REM.

Use the same family directory for the agent and family_admin.py. Configure a separate random admin token, an HTTPS address trusted by the phone and a parent-accessible direct reply address (--parent-origin). Ask before login, payment or opening network access. Check model authorization first. If blocked, explain the next action and resume once it is done. For local-only tests, explain that the phone cannot yet connect and skip generating invitations.

Report progress in three steps. Verify local services, connect the child phone over trusted HTTPS, then have the parent test AI and direct replies with Wi-Fi off. Mark untested steps as pending and explain how to resume. Never issue production invitations with localhost, loopback or untrusted certificates.

Verify service identity, admin connection, test pairing and both kinds of replies separately. List what still needs a phone. Do not use real family invitations for testing. Provide a private, locally copyable admin invitation on this computer with exactly two lines beginning with the required protocol labels “家庭服务：” and “管理口令：” and a 64-character random hexadecimal token. Keep tokens out of chats, logs and repositories. Explain how to invite a parent from the phone and what happens if the computer sleeps or goes offline. Do not send invitations on my behalf.
```

Privately copy the admin invitation to your iPhone. Open Whatcha, choose “I’m a child · Manage family” and tap Paste. Keep the admin invitation private. After connecting, use Invite family to create a separate invitation for each person.
