import { getFirestore, type Firestore } from 'firebase-admin/firestore';
import { getMessaging, type Messaging } from 'firebase-admin/messaging';
import * as logger from 'firebase-functions/logger';
import {
  FAMILY_MEMBERS_COLLECTION,
  FAMILY_SHIPPERS_TOPIC,
} from './constants';
import {
  buildNewOrderNotification,
  normalizeToken,
  sendFcmToMemberToken,
  sendFcmToTopic,
} from './fcm';
import type { FamilyMemberDocument, OrderDocument } from './types';

export interface NewOrderDependencies {
  db: Firestore;
  messaging: Messaging;
  now?: Date;
}

export interface NotifyNewOrderResult {
  mode: 'ASSIGNED_MEMBER' | 'ACTIVE_MEMBERS' | 'TOPIC_FALLBACK' | 'SKIPPED';
  sentCount: number;
  clearedTokenUids: string[];
  reason?: string;
}

export async function handleNewOrder(
  orderId: string,
  order: OrderDocument | undefined,
  deps?: Partial<NewOrderDependencies>,
): Promise<NotifyNewOrderResult> {
  if (!order) {
    logger.warn('notifyNewOrder invoked without order data', { orderId });
    return {
      mode: 'SKIPPED',
      sentCount: 0,
      clearedTokenUids: [],
      reason: 'EMPTY_ORDER',
    };
  }

  if (order.status && order.status !== 'PENDING') {
    logger.info('Skipping notifyNewOrder: non-pending order status', {
      orderId,
      status: order.status,
    });
    return {
      mode: 'SKIPPED',
      sentCount: 0,
      clearedTokenUids: [],
      reason: 'NON_PENDING_ORDER',
    };
  }

  const db = deps?.db ?? getFirestore();
  const messaging = deps?.messaging ?? getMessaging();
  const now = deps?.now ?? new Date();
  const createdBy = order.createdBy?.trim() || null;
  const assignedTo = order.assignedTo?.trim() || null;
  const notification = buildNewOrderNotification(orderId, order, now);

  // Case 1: Order assigned to a specific family member.
  if (assignedTo) {
    if (createdBy && assignedTo === createdBy) {
      logger.info('Skipping notifyNewOrder: assignee is creator', {
        orderId,
        assignedTo,
      });
      return {
        mode: 'SKIPPED',
        sentCount: 0,
        clearedTokenUids: [],
        reason: 'ASSIGNEE_IS_CREATOR',
      };
    }

    const memberSnap = await db
      .collection(FAMILY_MEMBERS_COLLECTION)
      .doc(assignedTo)
      .get();

    if (!memberSnap.exists) {
      logger.warn('Skipping notifyNewOrder: assigned member not found', {
        orderId,
        assignedTo,
      });
      return {
        mode: 'SKIPPED',
        sentCount: 0,
        clearedTokenUids: [],
        reason: 'ASSIGNEE_NOT_FOUND',
      };
    }

    const member = memberSnap.data() as FamilyMemberDocument | undefined;
    if (member?.isActive !== true) {
      logger.info('Skipping notifyNewOrder: assigned member inactive', {
        orderId,
        assignedTo,
      });
      return {
        mode: 'SKIPPED',
        sentCount: 0,
        clearedTokenUids: [],
        reason: 'ASSIGNEE_INACTIVE',
      };
    }

    const result = await sendFcmToMemberToken(
      db,
      messaging,
      assignedTo,
      member.fcmToken,
      notification,
    );

    return {
      mode: 'ASSIGNED_MEMBER',
      sentCount: result.sent ? 1 : 0,
      clearedTokenUids: result.tokenCleared ? [assignedTo] : [],
      reason: result.sent ? undefined : (result.errorCode ?? 'EMPTY_TOKEN'),
    };
  }

  // Case 2: Unassigned order — notify active family members excluding createdBy.
  const activeSnap = await db
    .collection(FAMILY_MEMBERS_COLLECTION)
    .where('isActive', '==', true)
    .get();

  const allActiveMembers = activeSnap.docs.map((doc) => ({
    uid: doc.id,
    data: doc.data() as FamilyMemberDocument,
  }));

  if (allActiveMembers.length === 0 && !createdBy) {
    const sent = await sendFcmToTopic(
      messaging,
      FAMILY_SHIPPERS_TOPIC,
      notification,
    );
    return {
      mode: 'TOPIC_FALLBACK',
      sentCount: sent ? 1 : 0,
      clearedTokenUids: [],
    };
  }

  // Pre-seed seenTokens with the creator's device token so the creator is
  // never buzzed even if two accounts share a physical phone.
  const seenTokens = new Set<string>();
  const candidateMembers: Array<{ uid: string; data: FamilyMemberDocument }> = [];

  for (const member of allActiveMembers) {
    if (createdBy && member.uid === createdBy) {
      const creatorToken = normalizeToken(member.data.fcmToken);
      if (creatorToken) {
        seenTokens.add(creatorToken);
      }
      continue;
    }
    candidateMembers.push(member);
  }

  if (candidateMembers.length === 0) {
    logger.info('Skipping notifyNewOrder: no active recipients besides creator', {
      orderId,
      createdBy,
    });
    return {
      mode: 'SKIPPED',
      sentCount: 0,
      clearedTokenUids: [],
      reason: 'NO_OTHER_ACTIVE_MEMBERS',
    };
  }

  const recipientsWithToken: Array<{ uid: string; token: string }> = [];

  for (const candidate of candidateMembers) {
    const token = normalizeToken(candidate.data.fcmToken);
    if (!token || seenTokens.has(token)) {
      continue;
    }
    seenTokens.add(token);
    recipientsWithToken.push({ uid: candidate.uid, token });
  }

  if (recipientsWithToken.length === 0) {
    logger.info(
      'No valid fcmTokens among active recipients; falling back to topic',
      { orderId, topic: FAMILY_SHIPPERS_TOPIC },
    );
    const sent = await sendFcmToTopic(
      messaging,
      FAMILY_SHIPPERS_TOPIC,
      notification,
    );
    return {
      mode: 'TOPIC_FALLBACK',
      sentCount: sent ? 1 : 0,
      clearedTokenUids: [],
      reason: 'NO_VALID_MEMBER_TOKENS',
    };
  }

  let sentCount = 0;
  const clearedTokenUids: string[] = [];

  const sendResults = await Promise.all(
    recipientsWithToken.map(async ({ uid, token }) => {
      const res = await sendFcmToMemberToken(
        db,
        messaging,
        uid,
        token,
        notification,
      );
      return { uid, res };
    }),
  );

  for (const { uid, res } of sendResults) {
    if (res.sent) {
      sentCount += 1;
    }
    if (res.tokenCleared) {
      clearedTokenUids.push(uid);
    }
  }

  return {
    mode: 'ACTIVE_MEMBERS',
    sentCount,
    clearedTokenUids,
  };
}
