#!/bin/zsh
# Prints the 16 ANSI colours and a Claude-style edit, then stays at a prompt.
for i in {0..15}; do printf "\e[38;5;%dm██%-3d\e[0m" $i $i; (( i == 7 )) && echo; done; echo
printf "\e[33m✳\e[0m fix the login test\n\e[32m⏺\e[0m Update(\e[35msrc/auth.ts\e[0m)\n"
printf "\e[32m+ return verify(token)\e[0m\n\e[31m- return token\e[0m\n\e[90m✓ 12 passed\e[0m\n"
exec /bin/zsh -i
