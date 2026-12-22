# bump-moonlight

Recovers Moonlight when it hangs on launch because macOS's game controller
service (`gamecontrollerd`) has a stuck virtual controller.

```sh
bump-moonlight             # kill Moonlight, restart controller services, reopen
bump-moonlight --no-open   # same, but don't reopen
./install.sh               # copy it into ~/.local/bin
```

Turn the Xbox controller off first. Restarting the services needs your password.
