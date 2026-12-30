# Builds the trial app without Gradle. Needs ANDROID_HOME and the library's .aar as $1.
set -e
bt=$(ls -d $ANDROID_HOME/build-tools/* | sort -V | tail -1); jar=$(ls $ANDROID_HOME/platforms/android-3[4-6]/android.jar | sort -V | head -1)
rm -rf w && mkdir -p w/x w/c w/apk/lib && unzip -q "$1" -d w/x
javac -nowarn -source 11 -target 11 -d w/c -cp $jar:w/x/classes.jar Trial.java
"$bt/d8" --min-api 24 --lib $jar --output w/apk $(find w/c -name '*.class') w/x/classes.jar 2>&1 | grep -v -i warning | tail -3
cp -r w/x/jni/x86_64 w/apk/lib/
"$bt/aapt2" link -o w/a.apk --manifest AndroidManifest.xml -I $jar
(cd w/apk && zip -q -r ../a.apk .)
"$bt/zipalign" -p -f 4 w/a.apk w/b.apk
keytool -genkeypair -keystore w/k.jks -storepass trialtrial -alias a -keyalg RSA -dname CN=trial 2>/dev/null
"$bt/apksigner" sign --ks w/k.jks --ks-pass pass:trialtrial w/b.apk
