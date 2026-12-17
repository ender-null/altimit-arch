#!/bin/sh
case $(printf 'Lock\nSuspend\nLog out\nRestart\nShut down' | fuzzel --dmenu --lines 5 --width 20) in
  Lock) swaylock ;;
  Suspend) systemctl suspend ;;
  'Log out') niri msg action quit ;;
  Restart) systemctl reboot ;;
  'Shut down') systemctl poweroff ;;
esac
