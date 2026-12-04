on run {daemon_file, agent_file, prefs_dir, root_prefs_dir, config_name, options_name, temporary_password_name}

  set sh1 to "echo " & quoted form of daemon_file & " > /Library/LaunchDaemons/com.carriez.RustDesk_service.plist && chown root:wheel /Library/LaunchDaemons/com.carriez.RustDesk_service.plist;"

  set sh2 to "echo " & quoted form of agent_file & " > /Library/LaunchAgents/com.carriez.RustDesk_server.plist && chown root:wheel /Library/LaunchAgents/com.carriez.RustDesk_server.plist;"

  set sh3 to "(umask 077; /bin/mkdir -p " & quoted form of root_prefs_dir & " || exit 1;"
  repeat with file_name in {config_name, options_name, temporary_password_name}
    set source_file to quoted form of (prefs_dir & "/" & file_name)
    set root_file to quoted form of (root_prefs_dir & "/" & file_name)
    set sh3 to sh3 & "if [ -f " & source_file & " ] && [ ! -e " & root_file & " ]; then /bin/cp -n " & source_file & " " & root_file & " || exit 1; fi;"
  end repeat
  set sh3 to sh3 & ") || exit 1;"

  set sh5 to "launchctl bootout system/com.carriez.RustDesk_service 2>/dev/null || launchctl unload -w /Library/LaunchDaemons/com.carriez.RustDesk_service.plist 2>/dev/null || true; launchctl bootstrap system /Library/LaunchDaemons/com.carriez.RustDesk_service.plist 2>/dev/null || launchctl load -w /Library/LaunchDaemons/com.carriez.RustDesk_service.plist;"

  set sh to sh3 & sh1 & sh2 & sh5

  do shell script sh with prompt "RustDesk wants to install daemon and agent" with administrator privileges
end run
