# Esegui dalla cartella del progetto DOPO "flutter create": python3 patch_android.py
import re, os, shutil, glob
m='android/app/src/main/AndroidManifest.xml'; s=open(m,encoding='utf8').read()
if 'RECORD_AUDIO' not in s:
    perms='''<uses-permission android:name="android.permission.INTERNET"/>
    <uses-permission android:name="android.permission.RECORD_AUDIO"/>
    <uses-permission android:name="android.permission.POST_NOTIFICATIONS"/>
    <uses-permission android:name="android.permission.SCHEDULE_EXACT_ALARM"/>
    <uses-permission android:name="android.permission.RECEIVE_BOOT_COMPLETED"/>
    <uses-permission android:name="android.permission.VIBRATE"/>
    <uses-permission android:name="android.permission.USE_EXACT_ALARM"/>
    <uses-permission android:name="android.permission.USE_BIOMETRIC"/>
    <queries><intent><action android:name="android.speech.RecognitionService"/></intent></queries>
'''
    s=s.replace('<application',perms+'    <application',1)
    rec='''<receiver android:exported="false" android:name="com.dexterous.flutterlocalnotifications.ScheduledNotificationReceiver"/>
        <receiver android:exported="false" android:name="com.dexterous.flutterlocalnotifications.ScheduledNotificationBootReceiver">
            <intent-filter><action android:name="android.intent.action.BOOT_COMPLETED"/></intent-filter>
        </receiver>
    </application>'''
    s=s.replace('</application>',rec,1)
    s=re.sub(r'android:label="[^"]*"','android:label="NOTE-APP"',s,1)
    open(m,'w',encoding='utf8').write(s); print('Manifest aggiornato')
for g in ['android/app/build.gradle','android/app/build.gradle.kts']:
    if not os.path.exists(g): continue
    t=open(g,encoding='utf8').read(); kts=g.endswith('kts')
    if 'coreLibraryDesugaring' not in t:
        if kts:
            t=t.replace('compileOptions {','compileOptions {\n        isCoreLibraryDesugaringEnabled = true',1)
            t+='\ndependencies {\n    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.0.4")\n}\n'
        else:
            t=t.replace('compileOptions {','compileOptions {\n        coreLibraryDesugaringEnabled true',1)
            t+='\ndependencies {\n    coreLibraryDesugaring "com.android.tools:desugar_jdk_libs:2.0.4"\n}\n'
    if 'minifyEnabled' not in t and 'isMinifyEnabled' not in t:
        t=t.replace('release {','release {\n            '+('isMinifyEnabled = false\n            isShrinkResources = false' if kts else 'minifyEnabled false\n            shrinkResources false'),1)
    t=re.sub(r'minSdk(Version)?\s*(=\s*)?(flutter\.minSdkVersion|\d+)',lambda m_:'minSdk'+('' if kts else 'Version')+(' = ' if kts else ' ')+'24',t,1)
    open(g,'w',encoding='utf8').write(t); print('Gradle aggiornato:',g)

# --- Blocco app con impronta (local_auth): serve FlutterFragmentActivity e tema AppCompat ---
for f in glob.glob('android/app/src/main/**/MainActivity.*', recursive=True):
    t=open(f,encoding='utf8').read()
    if 'FlutterFragmentActivity' not in t:
        t=t.replace('FlutterActivity','FlutterFragmentActivity')
        open(f,'w',encoding='utf8').write(t); print('MainActivity aggiornata:',f)
for f in glob.glob('android/app/src/main/res/values*/styles.xml'):
    t=open(f,encoding='utf8').read()
    def fix(mo):
        name=mo.group(1)
        return 'parent="Theme.AppCompat.Light.NoActionBar"' if 'Light' in name else 'parent="Theme.AppCompat.NoActionBar"'
    t2=re.sub(r'parent="@android:style/(Theme\.[A-Za-z.]*)"',fix,t)
    if t2!=t:
        open(f,'w',encoding='utf8').write(t2); print('Tema aggiornato:',f)

os.makedirs('android/app/src/main/res/raw', exist_ok=True)
for f in glob.glob('sounds/*.wav'):
    shutil.copy(f, 'android/app/src/main/res/raw/'); print('Suono copiato:', f)
