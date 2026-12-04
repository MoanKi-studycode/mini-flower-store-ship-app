import { getApps, initializeApp } from 'firebase-admin/app';
import { setGlobalOptions } from 'firebase-functions/v2';
import { FUNCTIONS_REGION, MAX_INSTANCES } from './constants';

// Lock Cloud Functions v2 region close to Vietnam and cap instances for $1 budget guard.
setGlobalOptions({
  region: FUNCTIONS_REGION,
  maxInstances: MAX_INSTANCES,
});

if (getApps().length === 0) {
  initializeApp();
}

// Cloud Function triggers `notifyNewOrder` (#6) and
// `notifyOrderChangedWhileDelivering` (#7) will be exported here.
