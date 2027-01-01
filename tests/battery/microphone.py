"""Talks into the microphone of an Android emulator, which hears nothing from the computer.

The emulator takes sound over gRPC. Its two messages are small, so they are written by hand here
instead of with a generator: see `injectAudio` in the emulator's own emulator_controller.proto."""

import threading

RATE = 48000
_CALL = "/android.emulation.control.EmulatorController/injectAudio"


def _number(value):
    """A number as protobuf writes it, seven bits at a time."""
    out = bytearray()
    while value > 0x7F:
        out.append(value & 0x7F | 0x80)
        value >>= 7
    out.append(value)
    return bytes(out)


def packet(sound):
    """An AudioPacket with one channel of 16-bit sound."""
    shape = b"\x08" + _number(RATE) + b"\x18\x01"
    return b"\x0a" + _number(len(shape)) + shape + b"\x1a" + _number(len(sound)) + sound


class Microphone:
    """Says the same again and again, or is silent. It always sends something: a microphone in a
    real room is never off."""

    def __init__(self, sound, silence, address="127.0.0.1:8554"):
        self._sounds = {True: sound, False: silence}
        self.talks = False
        self._address = address
        self.problem = None
        threading.Thread(target=self._run, daemon=True).start()

    def _packets(self):
        step = RATE // 50 * 2
        place = 0
        while True:
            sound = self._sounds[self.talks]
            place = 0 if place + step > len(sound) else place
            # The emulator takes the next one only when it needs it.
            yield packet(sound[place:place + step])
            place += step

    def _run(self):
        import grpc
        try:
            with grpc.insecure_channel(self._address) as channel:
                channel.stream_unary(_CALL, request_serializer=bytes,
                                     response_deserializer=bytes)(self._packets())
        except grpc.RpcError as error:
            self.problem = f"{error.code()}: {error.details()}"
