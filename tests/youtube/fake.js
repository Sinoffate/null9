// Stands in for YouTube's script, to test the trial programs without YouTube.
window.YT = {
  Player: class {
    constructor(_, { events }) {
      Object.assign(this, { events, state: -1, at: 0, since: 0 });
      setTimeout(() => events.onReady({ target: this }), 50);
    }
    now() { return this.state === 1 ? this.at + (performance.now() - this.since) / 1000 : this.at; }
    set(state, at = this.now()) {
      Object.assign(this, { at, since: performance.now(), state });
      this.events.onStateChange({ data: state });
    }
    loadVideoById({ startSeconds }) { setTimeout(() => this.set(1, startSeconds), 100); }
    cueVideoById({ startSeconds }) { setTimeout(() => this.set(5, startSeconds), 100); }
    getVideoData() { return { video_id: 'M7lc1UVf-VE' }; }
    setVolume(volume) { this.volume = volume; }
    getVolume() { return this.volume; }
    playVideo() { this.set(1); }
    pauseVideo() { this.set(2); }
    seekTo(at) { this.set(this.state, at); }
    getCurrentTime() { return this.now(); }
    getPlayerState() { return this.state; }
    getDuration() { return 1000; }
    getAvailablePlaybackRates() { return [0.5, 1, 2]; }
  },
};
