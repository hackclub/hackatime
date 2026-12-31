import { untrack } from "svelte";
import { Spring } from "svelte/motion";

// Hover state for a chart tooltip that follows the pointer.
export class ChartTooltip<T> {
  data = $state<T | null>(null);
  readonly x = new Spring<number | null>(null);
  readonly y = new Spring<number | null>(null);
  #hideTimer: ReturnType<typeof setTimeout> | undefined;

  show(data: T) {
    clearTimeout(this.#hideTimer);
    this.data = data;
  }

  // A hidden tooltip jumps to the pointer; a visible one glides there.
  moveTo(
    x: number,
    y: number,
    instant = untrack(() => this.x.target === null),
  ) {
    this.x.set(x, { instant });
    this.y.set(y, { instant });
  }

  // Leaving one element fires before entering its neighbour, so the hide
  // waits a tick for show() to cancel it instead of flickering.
  hide() {
    clearTimeout(this.#hideTimer);
    this.#hideTimer = setTimeout(() => this.clear());
  }

  clear() {
    clearTimeout(this.#hideTimer);
    this.data = null;
    this.x.set(null, { instant: true });
    this.y.set(null, { instant: true });
  }
}
