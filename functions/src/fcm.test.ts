import * as logger from 'firebase-functions/logger';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import {
  NEW_ORDER_CHANNEL_ID,
  URGENT_ALERT_CHANNEL_ID,
} from './constants';
import {
  buildNewOrderNotification,
  buildOrderCancelledAlert,
  buildOrderUpdatedAlert,
  extractFcmErrorCode,
  formatScheduledTime,
  formatVietnamDayMonth,
  getFlowerTypeLabel,
  isInvalidTokenError,
  normalizeToken,
  sendFcmToMemberToken,
  sendFcmToTopic,
  toDateOrNull,
  truncateText,
} from './fcm';
import {
  createFcmError,
  createMockFirestore,
  createMockMessaging,
  makeMember,
  makeOrder,
  makeTimestamp,
} from '../test/firebase_mocks';

describe('fcm utilities', () => {
  beforeEach(() => {
    vi.spyOn(logger, 'info').mockImplementation(() => undefined);
    vi.spyOn(logger, 'warn').mockImplementation(() => undefined);
    vi.spyOn(logger, 'error').mockImplementation(() => undefined);
  });

  describe('truncateText', () => {
    it('normalizes whitespace and keeps text within maxLength unchanged', () => {
      expect(truncateText('  23   Trần   Phú,\nNha Trang  ', 40)).toBe(
        '23 Trần Phú, Nha Trang',
      );
    });

    it('truncates long text with ellipsis at maxLength', () => {
      const result = truncateText('Công ty Cổ phần Thương mại Dịch vụ ABC', 15);
      expect(result.endsWith('…')).toBe(true);
      expect(result.length).toBeLessThanOrEqual(15);
    });
  });

  describe('toDateOrNull', () => {
    it('parses Date and TimestampLike values and rejects invalid inputs', () => {
      const validDate = new Date('2026-05-10T02:30:00.000Z');
      expect(toDateOrNull(validDate)).toEqual(validDate);
      expect(toDateOrNull(makeTimestamp(validDate))).toEqual(validDate);
      expect(toDateOrNull(new Date('invalid'))).toBeNull();
      expect(toDateOrNull(makeTimestamp(new Date('invalid')))).toBeNull();
      expect(toDateOrNull(null)).toBeNull();
      expect(toDateOrNull(undefined)).toBeNull();
    });
  });

  describe('formatScheduledTime', () => {
    const fixedNow = new Date('2026-05-10T01:00:00.000Z'); // 08:00 10/05 VN

    it('formats NOW mode with and without scheduledAt', () => {
      expect(
        formatScheduledTime(
          makeTimestamp('2026-05-10T02:15:00.000Z'),
          'NOW',
          fixedNow,
        ),
      ).toBe('Giao ngay (09:15)');
      expect(formatScheduledTime(null, 'NOW', fixedNow)).toBe('Giao ngay');
    });

    it('formats IN_15M, IN_30M, EARLY_MORNING, and CUSTOM on same day', () => {
      const sameDayTs = makeTimestamp('2026-05-10T02:30:00.000Z'); // 09:30 VN
      expect(formatScheduledTime(sameDayTs, 'IN_15M', fixedNow)).toBe(
        'Giao trong 15 phút (09:30)',
      );
      expect(formatScheduledTime(sameDayTs, 'IN_30M', fixedNow)).toBe(
        'Giao trong 30 phút (09:30)',
      );
      expect(formatScheduledTime(sameDayTs, 'EARLY_MORNING', fixedNow)).toBe(
        'Sáng sớm (09:30)',
      );
      expect(formatScheduledTime(sameDayTs, 'CUSTOM', fixedNow)).toBe('09:30');
    });

    it('includes day and month when scheduledAt is on a different Vietnam calendar day', () => {
      const nextDayDate = new Date('2026-05-11T00:00:00.000Z'); // 07:00 11/05 VN
      const nextDayTs = makeTimestamp(nextDayDate);
      const expectedDayMonth = formatVietnamDayMonth(nextDayDate);

      expect(expectedDayMonth).toMatch(/^11[-/]05$/);
      expect(formatScheduledTime(nextDayTs, 'EARLY_MORNING', fixedNow)).toBe(
        `Sáng sớm (07:00 ${expectedDayMonth})`,
      );
      expect(formatScheduledTime(nextDayTs, 'CUSTOM', fixedNow)).toBe(
        `07:00 ${expectedDayMonth}`,
      );
    });

    it('falls back to mode label or default text when scheduledAt is missing', () => {
      expect(formatScheduledTime(null, 'IN_30M', fixedNow)).toBe(
        'Giao trong 30 phút',
      );
      expect(formatScheduledTime(undefined, undefined, fixedNow)).toBe(
        'Chưa rõ giờ giao',
      );
    });
  });

  describe('getFlowerTypeLabel & normalizeToken', () => {
    it('maps all 4 standard flower types and defaults unknown/missing values', () => {
      expect(getFlowerTypeLabel('BOUQUET')).toBe('Bông lẻ/Bó');
      expect(getFlowerTypeLabel('BASKET')).toBe('Lẵng hoa');
      expect(getFlowerTypeLabel('STAND')).toBe('Đôn hoa');
      expect(getFlowerTypeLabel('WREATH')).toBe('Vòng hoa lớn');
      expect(getFlowerTypeLabel(undefined)).toBe('Đơn hoa');
    });

    it('trims valid tokens and normalizes empty/whitespace tokens to null', () => {
      expect(normalizeToken('  token-abc  ')).toBe('token-abc');
      expect(normalizeToken('   ')).toBeNull();
      expect(normalizeToken('')).toBeNull();
      expect(normalizeToken(null)).toBeNull();
      expect(normalizeToken(undefined)).toBeNull();
    });
  });

  describe('extractFcmErrorCode & isInvalidTokenError', () => {
    it('recognizes both direct .code and nested .errorInfo.code invalid token errors', () => {
      const unregistered = createFcmError(
        'messaging/registration-token-not-registered',
      );
      const invalidNested = createFcmError(
        'messaging/invalid-registration-token',
        true,
      );
      const transient = createFcmError('messaging/internal-error');

      expect(extractFcmErrorCode(unregistered)).toBe(
        'messaging/registration-token-not-registered',
      );
      expect(isInvalidTokenError(unregistered)).toBe(true);

      expect(extractFcmErrorCode(invalidNested)).toBe(
        'messaging/invalid-registration-token',
      );
      expect(isInvalidTokenError(invalidNested)).toBe(true);

      expect(extractFcmErrorCode(transient)).toBe('messaging/internal-error');
      expect(isInvalidTokenError(transient)).toBe(false);

      expect(extractFcmErrorCode('plain-string')).toBeNull();
      expect(isInvalidTokenError(null)).toBe(false);
    });
  });

  describe('notification builders', () => {
    it('builds new order notification with flower type, time, address, and banner', () => {
      const fixedNow = new Date('2026-05-10T01:00:00.000Z');
      const order = makeOrder();
      const content = buildNewOrderNotification('order-001', order, fixedNow);

      expect(content.title).toBe(
        'Đơn mới: Vòng hoa lớn • Giao trong 15 phút (09:30)',
      );
      expect(content.body).toBe(
        'Địa chỉ: 23 Trần Phú, Nha Trang\nBăng chữ: "Công ty XYZ kính viếng"',
      );
      expect(content.channelId).toBe(NEW_ORDER_CHANNEL_ID);
      expect(content.data).toEqual({
        type: 'NEW_ORDER',
        orderId: 'order-001',
        flowerType: 'WREATH',
        createdBy: 'uid-tin',
        deliveryTimeMode: 'IN_15M',
        addressText: '23 Trần Phú, Nha Trang',
      });
    });

    it('omits banner line and uses fallback address when missing', () => {
      const fixedNow = new Date('2026-05-10T01:00:00.000Z');
      const content = buildNewOrderNotification(
        'order-002',
        makeOrder({ addressText: '   ', bannerText: null, flowerType: 'BOUQUET' }),
        fixedNow,
      );

      expect(content.body).toBe('Địa chỉ: Chưa có địa chỉ');
      expect(content.title).toContain('Bông lẻ/Bó');
    });

    it('builds urgent cancel alert using fallback address and default reason when absent', () => {
      const { alertMessage, notification } = buildOrderCancelledAlert(
        'order-003',
        makeOrder({ addressText: '', cancelReason: '  ' }),
        '45 Lê Thánh Tôn, Nha Trang',
      );

      expect(alertMessage).toBe(
        'KHẨN: Đơn 45 Lê Thánh Tôn, Nha Trang ĐÃ BỊ HỦY — Lý do: Không ghi lý do',
      );
      expect(notification.channelId).toBe(URGENT_ALERT_CHANNEL_ID);
      expect(notification.data.type).toBe('ORDER_CANCELLED_WHILE_DELIVERING');
    });

    it('builds urgent update alert including banner text when banner changed', () => {
      const { alertMessage, notification } = buildOrderUpdatedAlert(
        'order-004',
        makeOrder({ bannerText: 'Chúc mừng khai trương hồng phát' }),
        ['băng chữ', 'giờ giao'],
      );

      expect(alertMessage).toBe(
        'CHÚ Ý: Đơn 23 Trần Phú, Nha Trang vừa được cập nhật băng chữ, giờ giao ("Chúc mừng khai trương hồng phát")!',
      );
      expect(notification.channelId).toBe(URGENT_ALERT_CHANNEL_ID);
      expect(notification.data.changedFields).toBe('băng chữ,giờ giao');
    });
  });

  describe('sendFcmToMemberToken & sendFcmToTopic', () => {
    it('skips sending when rawToken is empty or whitespace', async () => {
      const { db } = createMockFirestore();
      const { messaging, sendSpy } = createMockMessaging();
      const content = buildNewOrderNotification('order-001', makeOrder());

      const res = await sendFcmToMemberToken(
        db,
        messaging,
        'uid-bo',
        '   ',
        content,
      );

      expect(res).toEqual({
        sent: false,
        tokenCleared: false,
        errorCode: null,
      });
      expect(sendSpy).not.toHaveBeenCalled();
    });

    it('sets high-priority red Android config for urgent alerts', async () => {
      const { db } = createMockFirestore();
      const { messaging, sendSpy } = createMockMessaging();
      const { notification } = buildOrderUpdatedAlert(
        'order-001',
        makeOrder(),
        ['băng chữ'],
      );

      const res = await sendFcmToMemberToken(
        db,
        messaging,
        'uid-bo',
        '  valid-token-1  ',
        notification,
      );

      expect(res).toEqual({
        sent: true,
        tokenCleared: false,
        errorCode: null,
      });
      expect(sendSpy).toHaveBeenCalledWith(
        expect.objectContaining({
          token: 'valid-token-1',
          android: {
            priority: 'high',
            notification: {
              channelId: URGENT_ALERT_CHANNEL_ID,
              sound: 'default',
              priority: 'max',
              color: '#D32F2F',
              visibility: 'public',
            },
          },
        }),
      );
    });

    it('clears stale fcmToken in Firestore when FCM reports token unregistered/expired', async () => {
      const { db, memberUpdates } = createMockFirestore({
        members: { 'uid-bo': makeMember({ fcmToken: 'expired-token' }) },
      });
      const { messaging, sendSpy } = createMockMessaging();
      sendSpy.mockRejectedValueOnce(
        createFcmError('messaging/registration-token-not-registered'),
      );

      const content = buildNewOrderNotification('order-001', makeOrder());
      const res = await sendFcmToMemberToken(
        db,
        messaging,
        'uid-bo',
        'expired-token',
        content,
      );

      expect(res).toEqual({
        sent: false,
        tokenCleared: true,
        errorCode: 'messaging/registration-token-not-registered',
      });
      expect(memberUpdates).toEqual([
        { uid: 'uid-bo', payload: { fcmToken: null } },
      ]);
    });

    it('still resolves gracefully if clearing stale token fails in Firestore', async () => {
      const { db } = createMockFirestore({
        members: { 'uid-bo': makeMember({ fcmToken: 'bad-token' }) },
        failMemberUpdateUids: ['uid-bo'],
      });
      const { messaging, sendSpy } = createMockMessaging();
      sendSpy.mockRejectedValueOnce(
        createFcmError('messaging/invalid-registration-token', true),
      );

      const content = buildNewOrderNotification('order-001', makeOrder());
      const res = await sendFcmToMemberToken(
        db,
        messaging,
        'uid-bo',
        'bad-token',
        content,
      );

      expect(res).toEqual({
        sent: false,
        tokenCleared: true,
        errorCode: 'messaging/invalid-registration-token',
      });
    });

    it('does not clear token on transient non-token FCM errors', async () => {
      const { db, memberUpdates } = createMockFirestore({
        members: { 'uid-bo': makeMember({ fcmToken: 'healthy-token' }) },
      });
      const { messaging, sendSpy } = createMockMessaging();
      sendSpy.mockRejectedValueOnce(
        createFcmError('messaging/server-unavailable'),
      );

      const content = buildNewOrderNotification('order-001', makeOrder());
      const res = await sendFcmToMemberToken(
        db,
        messaging,
        'uid-bo',
        'healthy-token',
        content,
      );

      expect(res).toEqual({
        sent: false,
        tokenCleared: false,
        errorCode: 'messaging/server-unavailable',
      });
      expect(memberUpdates).toHaveLength(0);
    });

    it('sends to topic and returns false on error without throwing', async () => {
      const { messaging, sendSpy } = createMockMessaging();
      const content = buildNewOrderNotification('order-001', makeOrder());

      expect(await sendFcmToTopic(messaging, 'family_shippers', content)).toBe(
        true,
      );
      expect(sendSpy).toHaveBeenCalledWith(
        expect.objectContaining({
          topic: 'family_shippers',
          notification: { title: content.title, body: content.body },
        }),
      );

      sendSpy.mockRejectedValueOnce(new Error('network timeout'));
      expect(await sendFcmToTopic(messaging, 'family_shippers', content)).toBe(
        false,
      );
    });
  });
});
