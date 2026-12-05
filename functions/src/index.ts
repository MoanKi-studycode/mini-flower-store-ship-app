import { getApps, initializeApp } from 'firebase-admin/app';
import { setGlobalOptions } from 'firebase-functions/v2';
import {
  onDocumentCreated,
  onDocumentUpdated,
} from 'firebase-functions/v2/firestore';
import {
  FUNCTION_MEMORY,
  FUNCTION_TIMEOUT_SECONDS,
  FUNCTIONS_REGION,
  MAX_INSTANCES,
  MIN_INSTANCES,
  ORDERS_COLLECTION,
} from './constants';
import { handleNewOrder } from './notify_new_order';
import { handleOrderChangedWhileDelivering } from './notify_order_changed';
import type { OrderDocument } from './types';

// Lock Cloud Functions v2 region close to Vietnam and cap resources for $1 budget guard.
setGlobalOptions({
  region: FUNCTIONS_REGION,
  minInstances: MIN_INSTANCES,
  maxInstances: MAX_INSTANCES,
  memory: FUNCTION_MEMORY,
  timeoutSeconds: FUNCTION_TIMEOUT_SECONDS,
});

if (getApps().length === 0) {
  initializeApp();
}

export const notifyNewOrder = onDocumentCreated(
  `${ORDERS_COLLECTION}/{orderId}`,
  async (event) => {
    const orderId = event.params.orderId;
    const order = event.data?.data() as OrderDocument | undefined;
    await handleNewOrder(orderId, order);
  },
);

export const notifyOrderChangedWhileDelivering = onDocumentUpdated(
  `${ORDERS_COLLECTION}/{orderId}`,
  async (event) => {
    const orderId = event.params.orderId;
    const before = event.data?.before.data() as OrderDocument | undefined;
    const after = event.data?.after.data() as OrderDocument | undefined;
    await handleOrderChangedWhileDelivering(orderId, before, after);
  },
);
