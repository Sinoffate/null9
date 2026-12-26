// Records every input on the same clock, so that delays between them are exact.
function mono(left, right) {
  const mixed = new Float32Array(128);
  if (left) mixed.forEach((_, i) => (mixed[i] = (left[i] + right[i]) / 2));
  return mixed;
}

class Recorder extends AudioWorkletProcessor {
  constructor() {
    super();
    this.blocks = [];
    this.port.onmessage = () => {
      this.port.postMessage(this.blocks);
      this.blocks = null;
    };
  }

  process(inputs) {
    if (!this.blocks) return false;
    this.blocks.push(inputs.map(([left, right]) => mono(left, right ?? left)));
    return true;
  }
}
registerProcessor('recorder', Recorder);
