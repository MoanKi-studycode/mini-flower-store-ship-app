import { getApps, initializeApp } from 'firebase-admin/app';
import { setGlobalOptions } from 'firebase-functions/v2';

// Lock Cloud Functions v2 region close to Vietnam and cap instances for $1 budget guard.
setGlobalOptions({
  region: 'asia-southeast1',
  maxInstances: 10,
});

if (getApps().length === 0) {
  initializeApp();
}

// Triggers `notifyNewOrder` (#6) and `notifyOrderChangedWhileDelivering` (#7)
// will be exported from this entry point.
export const FUNCTIONS_REGION = 'asia-southeast1';
