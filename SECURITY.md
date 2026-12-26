# Security Policy / セキュリティポリシー

## Design

- Every request and reply is authenticated with HMAC-SHA256 using a 256-bit key shared by the two Macs. Stale (over 60 seconds) and replayed requests are dropped without an answer.
- The receiver answers private, link-local and loopback IPv4 addresses only.
- The only action a request can cause is pressing the one shortcut configured on the receiver.
- The trigger uses a discovered peer only after it proves it knows the key.
- Changes to the mouse use a non-persistent flag.

## Known limits

- Traffic is not encrypted. Someone on your network can see that a press happened, or block it.
- The key is a file readable by your user account (mode 600). To replace it, delete it, reinstall the trigger, and copy the new key.
- The receiver needs the Accessibility permission, which is powerful. Review the source before granting it.
- Replay protection is held in memory, so a request captured within the last 60 seconds could be replayed once after the receiver restarts. It would only open Actions Ring.

## Reporting a vulnerability / 脆弱性の報告

Please do not open a public issue. Use **Report a vulnerability** under the repository's **Security** tab. Never include your `secret.key`.

公開のIssueには書かず、**Security**タブの **Report a vulnerability** からご報告ください。`secret.key` は絶対に含めないでください。
