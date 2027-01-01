"""Bluetooth headphones made of software, for an Android emulator.

It needs bumble and an emulator that was started with `-packet-streamer-endpoint default`.
Android sees headphones with a microphone, for calls and for music. Each word on standard
input presses a button:

    hangup    the call button during a call (AT+CHUP)
    answer    the call button while it rings (ATA)
    redial    the call button without a call (AT+BLDN)
    play      the play button (AVRCP)
    pause     the pause button (AVRCP)
"""

import asyncio
import sys

from bumble import a2dp, avc, avdtp, avrcp, hci, hfp, rfcomm
from bumble.device import Device, DeviceConfiguration
from bumble.transport import open_transport

NAME = "Trial headphones"
CALL_BUTTONS = {"hangup": "AT+CHUP", "answer": "ATA", "redial": "AT+BLDN"}
PLAYER_BUTTONS = {
    "play": avc.PassThroughFrame.OperationId.PLAY,
    "pause": avc.PassThroughFrame.OperationId.PAUSE,
}
CALLS = hfp.HfConfiguration(
    supported_hf_features=[
        hfp.HfFeature.REMOTE_VOLUME_CONTROL,
        hfp.HfFeature.ENHANCED_CALL_STATUS,
        hfp.HfFeature.CODEC_NEGOTIATION,
    ],
    supported_hf_indicators=[],
    supported_audio_codecs=[hfp.AudioCodec.CVSD, hfp.AudioCodec.MSBC],
)


def say(text):
    print(text, flush=True)


class Headphones:
    def __init__(self, device):
        self.device = device
        self.calls = None
        self.player = avrcp.Protocol()
        self.has_player = False
        self.tasks = set()

        channel = rfcomm.Server(device).listen(self.on_calls)
        device.sdp_service_records = {
            1: hfp.make_hf_sdp_records(1, channel, CALLS),
            2: a2dp.make_audio_sink_service_sdp_records(2),
            3: avrcp.ControllerServiceSdpRecord(3).to_service_attributes(),
        }
        self.music = avdtp.Listener.for_device(device)
        self.music.on("connection", self.on_music)
        self.player.on("start", self.on_player)
        self.player.listen(device)
        device.on("sco_request", self.on_sound_wanted)
        device.on("sco_connection", self.on_sound)
        device.on("connection", lambda connection: say("connected"))

    def start(self, work):
        task = asyncio.ensure_future(work)
        self.tasks.add(task)
        task.add_done_callback(self.tasks.discard)

    def on_calls(self, dlc):
        self.calls = hfp.HfProtocol(dlc, CALLS)
        self.calls.on("ag_indicator", lambda it: say(f"phone says {it.indicator.value} = {it.current_status}"))
        self.start(self.calls.run())
        say("ready for calls")

    def on_music(self, server):
        sbc = a2dp.SbcMediaCodecInformation
        server.add_sink(
            avdtp.MediaCodecCapabilities(
                media_type=avdtp.AVDTP_AUDIO_MEDIA_TYPE,
                media_codec_type=a2dp.CodecType.SBC,
                media_codec_information=sbc(
                    sampling_frequency=sbc.SamplingFrequency(3),
                    channel_mode=sbc.ChannelMode(15),
                    block_length=sbc.BlockLength(15),
                    subbands=sbc.Subbands(3),
                    allocation_method=sbc.AllocationMethod(3),
                    minimum_bitpool_value=2,
                    maximum_bitpool_value=53,
                ),
            )
        )
        say("ready for music")

    def on_player(self):
        self.has_player = True
        say("ready for player buttons")

    def on_sound_wanted(self, connection, link_type):
        """Android opens the sound of a call. Nothing is done with it."""
        codec = self.calls.active_codec if self.calls else hfp.AudioCodec.CVSD
        if link_type == hci.HCI_Connection_Complete_Event.LinkType.SCO:
            kind = hfp.DefaultCodecParameters.SCO_CVSD_D1
        elif codec == hfp.AudioCodec.MSBC:
            kind = hfp.DefaultCodecParameters.ESCO_MSBC_T2
        else:
            kind = hfp.DefaultCodecParameters.ESCO_CVSD_S4
        self.start(
            self.device.send_async_command(
                hci.HCI_Enhanced_Accept_Synchronous_Connection_Request_Command(
                    bd_addr=connection.peer_address,
                    **hfp.ESCO_PARAMETERS[kind].asdict(),
                )
            )
        )

    def on_sound(self, link):
        say("sound of a call: on")
        link.on("disconnection", lambda reason: say("sound of a call: off"))

    async def press(self, button):
        if button in CALL_BUTTONS and self.calls:
            await self.calls.execute_command(CALL_BUTTONS[button])
        elif button in PLAYER_BUTTONS and self.has_player:
            for is_down in True, False:
                await self.player.send_key_event(PLAYER_BUTTONS[button], is_down)
        else:
            return say(f"{button}: not connected")
        say(f"{button}: Android took it")


async def main():
    async with await open_transport("android-netsim") as link:
        device = Device.from_config_with_hci(
            DeviceConfiguration(
                name=NAME,
                address=hci.Address("F0:F1:F2:F3:F4:F5"),
                # Worn, with a microphone.
                class_of_device=0x240404,
                classic_enabled=True,
                le_enabled=False,
            ),
            link.source,
            link.sink,
        )
        headphones = Headphones(device)
        await device.power_on()
        await device.set_discoverable(True)
        await device.set_connectable(True)
        say("on")
        loop = asyncio.get_running_loop()
        while line := await loop.run_in_executor(None, sys.stdin.readline):
            try:
                await asyncio.wait_for(headphones.press(line.strip()), 5)
            except Exception as error:
                say(f"{line.strip()}: refused, {error!r}")


if __name__ == "__main__":
    asyncio.run(main())
