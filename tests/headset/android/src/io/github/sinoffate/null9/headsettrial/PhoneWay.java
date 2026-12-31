package io.github.sinoffate.null9.headsettrial;

import android.content.ComponentName;
import android.content.Context;
import android.net.Uri;
import android.os.Bundle;
import android.telecom.CallAudioState;
import android.telecom.Connection;
import android.telecom.ConnectionRequest;
import android.telecom.ConnectionService;
import android.telecom.DisconnectCause;
import android.telecom.PhoneAccount;
import android.telecom.PhoneAccountHandle;
import android.telecom.TelecomManager;

/** Tells Android that the trial is a call, as apps for calls can since Android 8. */
public final class PhoneWay extends ConnectionService {
    private static TrialCall call;

    static void begin(Context context) {
        TelecomManager telecom = context.getSystemService(TelecomManager.class);
        PhoneAccountHandle account =
            new PhoneAccountHandle(new ComponentName(context, PhoneWay.class), "trial");
        try {
            telecom.registerPhoneAccount(PhoneAccount.builder(account, "Headset trial")
                .setCapabilities(PhoneAccount.CAPABILITY_SELF_MANAGED).build());
            Bundle extras = new Bundle();
            extras.putParcelable(TelecomManager.EXTRA_PHONE_ACCOUNT_HANDLE, account);
            telecom.placeCall(Uri.fromParts("sip", "trial@example.invalid", null), extras);
        } catch (RuntimeException error) {
            Report.add("phone: refused, " + error);
        }
    }

    static void end() {
        if (call != null) call.finish();
    }

    @Override
    public Connection onCreateOutgoingConnection(
        PhoneAccountHandle account, ConnectionRequest request) {
        call = new TrialCall();
        call.setConnectionProperties(Connection.PROPERTY_SELF_MANAGED);
        // Without this, Android ends the call when the person answers their phone.
        call.setConnectionCapabilities(
            Connection.CAPABILITY_HOLD | Connection.CAPABILITY_SUPPORT_HOLD);
        call.setAudioModeIsVoip(true);
        call.setActive();
        Report.add("phone: the call began");
        return call;
    }

    @Override
    public void onCreateOutgoingConnectionFailed(
        PhoneAccountHandle account, ConnectionRequest request) {
        Report.add("phone: Android allows no call now");
    }

    private static final class TrialCall extends Connection {
        private Boolean wasMuted;

        void finish() {
            setDisconnected(new DisconnectCause(DisconnectCause.LOCAL));
            destroy();
            call = null;
        }

        /** Nothing is ended here, to see whether an app may take "hang up" for "mute". */
        @Override
        public void onDisconnect() {
            Report.add("phone: hang up");
            TrialService.press("phone");
        }

        @Override
        public void onAbort() {
            Report.add("phone: abort");
        }

        @Override
        public void onHold() {
            Report.add("phone: hold");
            setOnHold();
        }

        @Override
        public void onUnhold() {
            Report.add("phone: go on");
            setActive();
        }

        @Override
        public void onAnswer() {
            Report.add("phone: answer");
        }

        @Override
        @SuppressWarnings("deprecation")
        public void onCallAudioStateChanged(CallAudioState state) {
            if (wasMuted != null && wasMuted == state.isMuted()) return;
            boolean isFirst = wasMuted == null;
            wasMuted = state.isMuted();
            Report.add("phone: Android says " + (wasMuted ? "muted" : "not muted"));
            if (!isFirst) TrialService.press("phone");
        }
    }
}
