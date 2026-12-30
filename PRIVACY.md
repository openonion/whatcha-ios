# Privacy Policy · 隐私政策

Whatcha (在干嘛) · Effective 2026-12-29

[English](#english) · [中文](#中文)

## English

Whatcha lets family members pair and exchange messages. The child can send a reply directly or authorize AI replies based on shared notes. The app has no advertising, analytics or tracking SDK.

**What stays on the phone**

- The conversation: your messages, the agent's replies and the session ID.
- The pairing: the agent's address and the code from the family invitation.
- The phone's own Ed25519 signing key, created when you first open parent mode and kept in the iOS Keychain on this device only.
- Photos and recordings you choose to send are kept with the conversation. The child-side administrator connection is saved in the iOS Keychain on that device only.

iOS may include the conversation and the pairing in your device backup. Deleting the app removes local conversations and pairing information. iOS may retain Keychain items. A fresh installation cannot reopen the admin connection without a new local receipt, which is excluded from backups. The child dashboard stores local read markers without message bodies and clears them on disconnect or deletion. The offline demo uses no family service and is cleared when closed.

Disconnecting the child phone leaves parent pairings and server history intact. In child settings, hold to confirm Delete family data to revoke regular family invitations and pairings and remove their server conversations, media, direct replies, requests and notification registrations. The app clears the local admin connection and pending child messages. The service retains address fingerprints to enforce revocation. This does not erase other phones’ copies, backups, operator credentials, shared notes or third-party records.

**The clipboard**

The app reads the clipboard when you tap a native Paste button to use a family pairing invitation or a private management invitation. After successful setup the app clears that pasted admin invitation if the clipboard has not changed.

**What leaves the phone**

The app connects over an encrypted connection (TLS) to the public relay at oo.openonion.ai, which forwards to your family's agent:

- the phone's public address, derived from its key, and signatures that prove each message came from this phone;
- the agent's address, and the invite code on first connection;
- the messages you send, including selected photos and recorded voice, with timestamps and the session ID.

The relay forwards messages and does not keep their content. Like any server, it sees your IP address while you are connected. Your family's service receives the messages and keeps its conversation copy. Its configured AI and transcription services process relevant messages and authorized shared notes to produce replies or transcripts.

For invitations, direct replies and child management, the app also uses the family's HTTPS service. If the child enables iPhone reminders, that service registers the device token and sends Apple a generic alert. The alert contains no message text or sender name.

Messages, selected photos, voice recordings and device identifiers (including the optional push token) are linked to your device or family pairing. They are used only for app functionality, never for tracking.

**Contact**

Questions or requests: open an issue at https://github.com/openonion/whatcha-ios/issues.

## 中文

「在干嘛」让家人配对和收发消息。孩子可以本人回复，也可以授权 AI 使用共享笔记代答。App 不含广告、统计分析或追踪 SDK。

**留在手机上的**

- 对话：你发的消息、智能体的回复和会话编号。
- 配对：邀请中的智能体地址和配对凭证。
- 手机自己的 Ed25519 签名密钥，首次打开家长端时生成，只保存在这台设备的 iOS 钥匙串里。
- 选中并发送的照片和录音随会话一起保存在本机。孩子端的管理员连接仅保存在本机 iOS 钥匙串。

iOS 可能把对话和配对放进设备备份。删除 App 会清除本机的对话和配对信息。iOS 可能保留钥匙串项目，但管理连接需要本次安装独有且不参与备份的本机凭据，重装后不能自动恢复。孩子端在本机记录已读标记，不保存留言正文到偏好设置。退出管理或删除家庭数据时清除标记。演示家庭不连接家庭服务，关闭后清空。

仅退出孩子端不会解除家长配对，也不会删除服务端历史。在孩子端设置中选择「删除家庭数据」并长按确认，可撤销普通家人邀请和配对，删除家庭服务上相应的会话、媒体、本人回复、转告和提醒登记，同时清除本机管理连接及待发送的孩子留言。服务保留地址指纹，以阻止已撤销的设备访问。其他手机的副本、备份、服务配置凭据、共享笔记及第三方记录不受影响。

**剪贴板**

你点「粘贴」按钮时，App 会读取剪贴板中的家人配对口令或私人管理邀请。连接成功后，如果剪贴板内容没有变化，App 会清除刚粘贴的管理邀请。

**离开手机的**

App 通过加密连接（TLS）连到公共中继 oo.openonion.ai，再由它转给你家的智能体：

- 由密钥算出的手机公开地址，以及证明每条消息来自这台手机的签名；
- 智能体地址，首次连接时还有邀请码；
- 你发送的消息，包括主动选择的照片和录音，以及时间戳和会话编号。

中继只转发消息，不保存消息内容。连接期间能看到你的 IP 地址。家庭服务会接收消息并保存会话。服务使用其配置的 AI 和转写服务处理相关消息和获准共享的笔记，生成回复或转写结果。

配对邀请、本人回复和孩子端管理也会连接家庭的 HTTPS 服务。孩子开启 iPhone 提醒后，家庭服务会注册设备令牌，并通过 Apple 发送通用提醒。提醒不含消息正文或发件人姓名。

消息、选中发送的照片、语音和设备标识符（包括可选的推送令牌）与设备或家庭配对关联，仅用于提供 App 功能，不用于追踪。

**联系我们**

有问题或请求，请在 https://github.com/openonion/whatcha-ios/issues 提 issue。
