import { $ } from "bun";

await $`${import.meta.dir}/../../tools/fetch-ovis.sh --verify`;
