import type { Firestore } from 'firebase-admin/firestore';
import type { Messaging } from 'firebase-admin/messaging';
import * as logger from 'firebase-functions/logger';
import {
  FAMILY_MEMBERS_COLLECTION,
  INVALID_FCM_TOKEN_ERROR_CODES,
  NEW_ORDER_CHANNEL_ID,
  VIETNAM_TIMEZONE,
} from './constants';
import type {
  DeliveryTimeMode,
  FcmNotificationContent,
  FlowerType,
  OrderDocument,
  TimestampLike,
} from './types';

export const FLOWER_TYPE_LABELS: Record<FlowerType, string> = {
  BOUQUET: 'Bông lẻ/Bó',
  BASKET: 'Lẵng hoa',
  STAND: 'Đôn hoa',
  WREATH: 'Vòng hoa lớn',
};

const DELIVERY_MODE_LABELS: Record<DeliveryTimeMode, string> = {
  NOW: 'Giao ngay',
  IN_15M: 'Giao trong 15 phút',
  IN_30M: 'Giao trong 30 phút',
  EARLY_MORNING: 'Sáng sớm',
  CUSTOM: 'Hẹn giờ',
};

export function toDateOrNull(
  value: TimestampLike | Date | null | undefined,
): Date | null {
  if (!value) {
    return null;
  }
  if (value instanceof Date) {
    return Number.isNaN(value.getTime()) ? null : value;
  }
  if (typeof value.toDate === 'function') {
    const date = value.toDate();
    return Number.isNaN(date.getTime()) ? null : date;
  }
  return null;
}

export function formatVietnamTime(date: Date): string {
  return new Intl.DateTimeFormat('vi-VN', {
    timeZone: VIETNAM_TIMEZONE,
    hour: '2-digit',
    minute: '2-digit',
    hour12: false,
  }).format(date);
}

export function formatScheduledTime(
  scheduledAt: TimestampLike | Date | null | undefined,
  deliveryTimeMode?: DeliveryTimeMode,
): string {
  const date = toDateOrNull(scheduledAt);
  const modeLabel = deliveryTimeMode
    ? DELIVERY_MODE_LABELS[deliveryTimeMode]
    : undefined;

  if (deliveryTimeMode === 'NOW') {
    return date ? `Giao ngay (${formatVietnamTime(date)})` : 'Giao ngay';
  }

  if (date) {
    const hhmm = formatVietnamTime(date);
    if (deliveryTimeMode === 'EARLY_MORNING') {
      return `Sáng sớm (${hhmm})`;
    }
    if (deliveryTimeMode === 'IN_15M' || deliveryTimeMode === 'IN_30M') {
      return `${modeLabel} (${hhmm})`;
    }
    return hhmm;
  }

  return modeLabel ?? 'Chưa rõ giờ giao';
}

export function getFlowerTypeLabel(flowerType?: FlowerType): string {
  if (!flowerType) {
    return 'Đơn hoa';
  }
  return FLOWER_TYPE_LABELS[flowerType] ?? 'Đơn hoa';
}

export function normalizeToken(token: string | null | undefined): string | null {
  if (typeof token !== 'string') {
    return null;
  }
  const trimmed = token.trim();
  return trimmed.length > 0 ? trimmed : null;
}

export function extractFcmErrorCode(error: unknown): string | null {
  if (typeof error !== 'object' || error === null) {
    return null;
  }
  const errObj = error as { code?: unknown; errorInfo?: { code?: unknown } };
  if (typeof errObj.code === 'string') {
    return errObj.code;
  }
  if (errObj.errorInfo && typeof errObj.errorInfo.code === 'string') {
    return errObj.errorInfo.code;
  }
  return null;
}

export function isInvalidTokenError(error: unknown): boolean {
  const code = extractFcmErrorCode(error);
  return code !== null && INVALID_FCM_TOKEN_ERROR_CODES.has(code);
}

export function buildNewOrderNotification(
  orderId: string,
  order: OrderDocument,
): FcmNotificationContent {
  const flowerLabel = getFlowerTypeLabel(order.flowerType);
  const timeLabel = formatScheduledTime(order.scheduledAt, order.deliveryTimeMode);
  const address = order.addressText?.trim() || 'Chưa có địa chỉ';
  const banner = order.bannerText?.trim();

  const title = `Đơn mới: ${flowerLabel} • ${timeLabel}`;
  const bodyParts = [`Địa chỉ: ${address}`];
  if (banner) {
    bodyParts.push(`Băng chữ: "${banner}"`);
  }

  return {
    title,
    body: bodyParts.join('\n'),
    channelId: NEW_ORDER_CHANNEL_ID,
    data: {
      type: 'NEW_ORDER',
      orderId,
      flowerType: order.flowerType ?? '',
      createdBy: order.createdBy ?? '',
      deliveryTimeMode: order.deliveryTimeMode ?? '',
      addressText: address,
    },
  };
}

export interface SendTokenResult {
  sent: boolean;
  tokenCleared: boolean;
  errorCode: string | null;
}

export async function clearStaleMemberToken(
  db: Firestore,
  memberUid: string,
): Promise<void> {
  try {
    await db
      .collection(FAMILY_MEMBERS_COLLECTION)
      .doc(memberUid)
      .update({ fcmToken: null });
    logger.info('Cleared stale fcmToken for family member', { memberUid });
  } catch (clearError) {
    logger.warn('Failed to clear stale fcmToken', { memberUid, clearError });
  }
}

export async function sendFcmToMemberToken(
  db: Firestore,
  messaging: Messaging,
  memberUid: string,
  rawToken: string | null | undefined,
  content: FcmNotificationContent,
): Promise<SendTokenResult> {
  const token = normalizeToken(rawToken);
  if (!token) {
    logger.info('Skipping FCM send: empty fcmToken', { memberUid });
    return { sent: false, tokenCleared: false, errorCode: null };
  }

  try {
    await messaging.send({
      token,
      notification: {
        title: content.title,
        body: content.body,
      },
      android: {
        priority: 'high',
        notification: {
          channelId: content.channelId,
          sound: 'default',
        },
      },
      data: content.data,
    });
    return { sent: true, tokenCleared: false, errorCode: null };
  } catch (error) {
    const errorCode = extractFcmErrorCode(error);
    if (isInvalidTokenError(error)) {
      logger.warn('FCM token invalid or unregistered; clearing token', {
        memberUid,
        errorCode,
      });
      await clearStaleMemberToken(db, memberUid);
      return { sent: false, tokenCleared: true, errorCode };
    }
    logger.error('Failed to send FCM to member token', {
      memberUid,
      errorCode,
      error,
    });
    return { sent: false, tokenCleared: false, errorCode };
  }
}

export async function sendFcmToTopic(
  messaging: Messaging,
  topic: string,
  content: FcmNotificationContent,
): Promise<boolean> {
  try {
    await messaging.send({
      topic,
      notification: {
        title: content.title,
        body: content.body,
      },
      android: {
        priority: 'high',
        notification: {
          channelId: content.channelId,
          sound: 'default',
        },
      },
      data: content.data,
    });
    return true;
  } catch (error) {
    logger.error('Failed to send FCM to topic', { topic, error });
    return false;
  }
}
