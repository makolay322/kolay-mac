# Kolay Link (Mac side)

Module `KolayLink`. The protocol and plan live in [kolay-apps](https://github.com/makolay322/kolay-apps/tree/main/docs/link); the Mac listens, the phone connects.

- The port (47821, or a free one) is open only while a phone is paired or "Add device" is open.
- Both certificates are in `~/Library/Application Support/Kolay Link/settings.json`, the private key in `key` next to it (mode 0600). It is not a keychain item on purpose: without an Apple team ID the keychain asks for the login password after every update.
- `KolayMac --self-test` checks the protocol test vectors.
