import { getFirestore, type Firestore } from 'firebase-admin/firestore';
import { getMessaging, type Messaging } from 'firebase-admin/messaging';
import * as logger from 'firebase-functions/logger';
import {
  FAMILY_MEMBERS_COLLECTION,
  ORDERS_COLLECTION,
} from './constants';
import {
  buildOrderCancelledAlert,
  buildOrderUpdatedAlert,
  sendFcmToMemberToken,
  toDateOrNull,
} from './fcm';
import type { FamilyMemberDocument, OrderDocument } from './types';

export interface OrderChangedDependencies {
  db: Firestore;
  messaging: Messaging;
}

export interface NotifyOrderChangedResult {
  action: 'CANCELLED_ALERT' | 'UPDATED_ALERT' | 'SKIPPED';
  sent: boolean;
  alertMessageUpdated: boolean;
  tokenCleared: boolean;
  reason?: string;
}

function normalizeOptionalString(value: string | null | undefined): string {
  return typeof value === 'string' ? value.trim() : '';
}

function getTimestampMillis(
  value: OrderDocument['scheduledAt'],
): number | null {
  const date = toDateOrNull(value);
  return date ? date.getTime() : null;
}

export function detectDeliveringOrderChanges(
  before: OrderDocument,
  after: OrderDocument,
): string[] {
  const changedLabels: string[] = [];

  if (
    normalizeOptionalString(before.bannerText) !==
    normalizeOptionalString(after.bannerText)
  ) {
    changedLabels.push('băng chữ');
  }

  if (
    normalizeOptionalString(before.addressText) !==
    normalizeOptionalString(after.addressText)
  ) {
    changedLabels.push('địa chỉ');
  }

  if (
    getTimestampMillis(before.scheduledAt) !==
    getTimestampMillis(after.scheduledAt)
  ) {
    changedLabels.push('giờ giao');
  }

  return changedLabels;
}

export function isSelfAlertUpdateOnly(
  before: OrderDocument,
  after: OrderDocument,
): boolean {
  return (
    before.status === after.status &&
    normalizeOptionalString(before.lastAlertMessage) !==
      normalizeOptionalString(after.lastAlertMessage) &&
    detectDeliveringOrderChanges(before, after).length === 0
  );
}

export async function handleOrderChangedWhileDelivering(
  orderId: string,
  before: OrderDocument | undefined,
  after: OrderDocument | undefined,
  deps?: Partial<OrderChangedDependencies>,
): Promise<NotifyOrderChangedResult> {
  if (!before || !after) {
    logger.warn('notifyOrderChangedWhileDelivering missing before/after data', {
      orderId,
    });
    return {
      action: 'SKIPPED',
      sent: false,
      alertMessageUpdated: false,
      tokenCleared: false,
      reason: 'MISSING_SNAPSHOT',
    };
  }

  // Only trigger alerts when the order was actively being delivered.
  if (before.status !== 'DELIVERING') {
    return {
      action: 'SKIPPED',
      sent: false,
      alertMessageUpdated: false,
      tokenCleared: false,
      reason: 'BEFORE_NOT_DELIVERING',
    };
  }

  // Explicit infinite-loop barrier: ignore echoes triggered when this function
  // itself writes `lastAlertMessage`.
  if (isSelfAlertUpdateOnly(before, after)) {
    return {
      action: 'SKIPPED',
      sent: false,
      alertMessageUpdated: false,
      tokenCleared: false,
      reason: 'SELF_ALERT_UPDATE_ONLY',
    };
  }

  const isCancelled = after.status === 'CANCELLED';
  const changedFields =
    after.status === 'DELIVERING'
      ? detectDeliveringOrderChanges(before, after)
      : [];

  if (!isCancelled && changedFields.length === 0) {
    return {
      action: 'SKIPPED',
      sent: false,
      alertMessageUpdated: false,
      tokenCleared: false,
      reason: 'NO_RELEVANT_CHANGE',
    };
  }

  const db = deps?.db ?? getFirestore();
  const messaging = deps?.messaging ?? getMessaging();

  const targetUid = isCancelled
    ? before.assignedTo?.trim() || after.assignedTo?.trim() || null
    : after.assignedTo?.trim() || before.assignedTo?.trim() || null;

  const { alertMessage, notification } = isCancelled
    ? buildOrderCancelledAlert(orderId, after, before.addressText)
    : buildOrderUpdatedAlert(orderId, after, changedFields);

  const action: NotifyOrderChangedResult['action'] = isCancelled
    ? 'CANCELLED_ALERT'
    : 'UPDATED_ALERT';

  // Run lastAlertMessage persistence in parallel with urgent FCM delivery
  // so red push alerts reach the shipper with minimal latency.
  const persistAlertTask = (async (): Promise<boolean> => {
    if (after.lastAlertMessage === alertMessage) {
      return false;
    }
    try {
      await db
        .collection(ORDERS_COLLECTION)
        .doc(orderId)
        .update({ lastAlertMessage: alertMessage });
      return true;
    } catch (updateError) {
      logger.error('Failed to update lastAlertMessage on order', {
        orderId,
        updateError,
      });
      return false;
    }
  })();

  const sendAlertTask = (async (): Promise<{
    sent: boolean;
    tokenCleared: boolean;
    reason?: string;
  }> => {
    if (!targetUid) {
      logger.warn('Order changed while delivering without assignedTo', {
        orderId,
        action,
      });
      return {
        sent: false,
        tokenCleared: false,
        reason: 'NO_ASSIGNED_SHIPPER',
      };
    }

    const memberSnap = await db
      .collection(FAMILY_MEMBERS_COLLECTION)
      .doc(targetUid)
      .get();

    if (!memberSnap.exists) {
      logger.warn('Assigned shipper document not found for urgent alert', {
        orderId,
        targetUid,
      });
      return {
        sent: false,
        tokenCleared: false,
        reason: 'ASSIGNEE_NOT_FOUND',
      };
    }

    const member = memberSnap.data() as FamilyMemberDocument | undefined;
    if (member?.isActive !== true) {
      logger.info('Skipping urgent alert: assigned shipper inactive', {
        orderId,
        targetUid,
      });
      return {
        sent: false,
        tokenCleared: false,
        reason: 'ASSIGNEE_INACTIVE',
      };
    }

    const sendResult = await sendFcmToMemberToken(
      db,
      messaging,
      targetUid,
      member.fcmToken,
      notification,
    );

    return {
      sent: sendResult.sent,
      tokenCleared: sendResult.tokenCleared,
      reason: sendResult.sent ? undefined : (sendResult.errorCode ?? 'EMPTY_TOKEN'),
    };
  })();

  const [alertMessageUpdated, pushOutcome] = await Promise.all([
    persistAlertTask,
    sendAlertTask,
  ]);

  return {
    action,
    sent: pushOutcome.sent,
    alertMessageUpdated,
    tokenCleared: pushOutcome.tokenCleared,
    reason: pushOutcome.reason,
  };
}
