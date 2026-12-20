"""Find (or register) the iPhone app in the user's Firebase project and write ios_fcm.json with its options.

usage: python3 fcm_config_ios.py <app.json>      (Flutter project root)
env:   FIREBASE_SA_JSON  service-account JSON (Firebase Admin role)
The iOS bundle id is appId with '_' -> '-'. Sideloadly signs with "<bundle>.<TEAMID>"; an existing Firebase iOS app
whose bundle id is exactly that or starts with "<bundle>." is reused, so add it in Firebase with the signed bundle id.
Prints only non-secret information. Exit 0 + "FCM-IOS-OK" when ios_fcm.json was written.
"""
import base64
import json
import os
import plistlib
import re
import sys
import time

import jwt
import requests

app = json.load(open(sys.argv[1], encoding='utf-8'))
bid = re.sub(r'[^A-Za-z0-9.-]', '-', app.get('appId') or 'com.aibuilder.app')
name = (app.get('appName') or bid)[:50]


def die(msg):
    print('FCM-IOS-ERROR: ' + msg)
    print('::warning title=Firebase iOS::' + msg)
    sys.exit(2)


raw = os.environ.get('FIREBASE_SA_JSON', '')
if not raw:
    die('ملف حساب الخدمة غير موجود')
try:
    sa = json.loads(raw)
except Exception:
    die('ملف حساب الخدمة غير صالح')
pid = sa.get('project_id')
now = int(time.time())
assertion = jwt.encode({'iss': sa['client_email'], 'scope': 'https://www.googleapis.com/auth/firebase https://www.googleapis.com/auth/cloud-platform',
                        'aud': 'https://oauth2.googleapis.com/token', 'iat': now, 'exp': now + 3000},
                       sa['private_key'], algorithm='RS256', headers={'kid': sa.get('private_key_id')})
tok = requests.post('https://oauth2.googleapis.com/token', timeout=30,
                    data={'grant_type': 'urn:ietf:params:oauth:grant-type:jwt-bearer', 'assertion': assertion})
if tok.status_code != 200:
    die('قوقل رفضت حساب الخدمة (%d)' % tok.status_code)
H = {'Authorization': 'Bearer ' + tok.json()['access_token']}
BASE = 'https://firebase.googleapis.com/v1beta1/projects/%s' % pid


def req(method, url, **kw):
    r = requests.request(method, url, headers=H, timeout=60, **kw)
    if r.status_code >= 400:
        try:
            msg = r.json()['error']['message']
        except Exception:
            msg = r.text[:200]
        die('Firebase %s → %d: %s' % (url.split('/v1beta1/')[-1].split('?')[0], r.status_code, msg))
    return r.json() if r.content else {}


def ios_apps():
    return req('GET', BASE + '/iosApps?pageSize=100').get('apps', [])


apps = ios_apps()
exact = [a for a in apps if a.get('bundleId') == bid]
signed = [a for a in apps if str(a.get('bundleId', '')).startswith(bid + '.')]
pick = (signed or exact or [None])[0]
created = False
if not pick:
    op = req('POST', BASE + '/iosApps', json={'bundleId': bid, 'displayName': name})
    for _ in range(30):
        if op.get('done'):
            break
        time.sleep(2)
        op = req('GET', 'https://firebase.googleapis.com/v1beta1/' + op['name'])
    if 'error' in op:
        die('تعذر تسجيل تطبيق الآيفون في Firebase: ' + str(op['error'].get('message')))
    apps = ios_apps()
    pick = ([a for a in apps if a.get('bundleId') == bid] or [None])[0]
    if not pick:
        die('تعذر تسجيل تطبيق الآيفون في Firebase')
    created = True
cfg = req('GET', BASE + '/iosApps/%s/config' % pick['appId'])
pl = plistlib.loads(base64.b64decode(cfg['configFileContents']))
opts = {'googleAppID': pl['GOOGLE_APP_ID'], 'gcmSenderID': pl['GCM_SENDER_ID'], 'apiKey': pl.get('API_KEY', ''),
        'projectID': pl.get('PROJECT_ID', pid), 'bundleID': pick['bundleId']}
json.dump(opts, open('ios_fcm.json', 'w'))
print('FCM-IOS-OK', pid, 'firebase bundle:', pick['bundleId'], '(registered now — add the APNs key for it in Firebase)' if created else '(existing)')
if pick['bundleId'] == bid:
    print('::notice title=Firebase iOS::تطبيق الآيفون مسجّل في Firebase باسم %s. لو Sideloadly يضيف رقم الفريق لاسم الحزمة، أضف تطبيق آيفون في Firebase بالاسم الموقّع (%s.TEAMID) وارفع له مفتاح APNs.' % (bid, bid))
