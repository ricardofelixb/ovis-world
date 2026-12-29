import type { DeskBackendFactory } from "../terminal/focus";
import { interaction } from "./interaction";
import { observePane } from "./observe";
import { terminalPool } from "./pool";

type Config = Parameters<typeof observePane>[0];

export function ovisDesk(config: Config): DeskBackendFactory {
  return lost => {
    const pool = terminalPool(config, lost);
    return {
      sync: pool.sync,
      dispose: pool.dispose,
      attach(agent, screen, state, mirror) {
        const peer = interaction(config, agent, screen, state, mirror);
        return { peer, stop: observePane(config, agent, screen, peer, pool) };
      },
    };
  };
}
