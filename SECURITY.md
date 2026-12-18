# Security

Rewarp opens files of every kind, so a file that crashes it or makes it do something else is a
security bug. Please report it privately through GitHub's
[private vulnerability reporting](https://github.com/KorelUyar/rewarp/security/advisories/new),
not in a public issue. You'll get an answer within a week.

What counts: a file that makes Rewarp read or write outside the file being converted, go online,
run code, lose or damage the original; an update that installs without being genuine.

Updates: the app only installs a release whose code signature matches the installed app's
(same bundle id and certificate) and whose version is newer; otherwise nothing is changed.
