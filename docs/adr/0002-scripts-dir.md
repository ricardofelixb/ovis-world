# 0002. Put repository commands in tools/

Bigpowers owns `scripts/`. In the main checkout that path links to the installed package, so writing there would change the runner outside this repository.

Keep project commands and pins under `tools/`. Downloaded tools stay in the ignored `tools/bin/` directory. Neither setup nor checks require Bigpowers.
