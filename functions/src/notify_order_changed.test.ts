import { beforeEach, describe, expect, it } from 'vitest';
import { URGENT_ALERT_CHANNEL_ID } from './constants';
import {
  detectDeliveringOrderChanges,
  handleOrderChangedWhileDelivering,
  isSelfAlertUpdateOnly,
} from './notify_order_changed';
import {
  createFcmError,
  createMockFirestore,
  createMockMessaging,
  makeMember,
  makeOrder,
  makeTimestamp,
  silenceLogger,
} from '../test/firebase_mocks';

describe('handleOrderChangedWhileDelivering (notifyOrderChangedWhileDelivering)', () => {
  beforeEach(() => {
    silenceLogger();
  });

  describe('pure change detection helpers', () => {
    it('detects changes across bannerText, addressText, and scheduledAt', () => {
      const before = makeOrder({
        status: 'DELIVERING',
        bannerText: 'Công ty A kính viếng',
        addressText: '23 Trần Phú',
        scheduledAt: makeTimestamp('2026-05-10T02:30:00.000Z'),
      });
      const after = makeOrder({
        status: 'DELIVERING',
        bannerText: 'Công ty B chúc mừng',
        addressText: '45 Lê Thánh Tôn',
        scheduledAt: makeTimestamp('2026-05-10T03:00:00.000Z'),
      });

      expect(detectDeliveringOrderChanges(before, after)).toEqual([
        'băng chữ',
        'địa chỉ',
        'giờ giao',
      ]);
    });

    it('ignores whitespace-only differences and treats equal Date/TimestampLike as unchanged', () => {
      const before = makeOrder({
        status: 'DELIVERING',
        bannerText: '  Công ty XYZ kính viếng  ',
        addressText: '23 Trần Phú',
        scheduledAt: makeTimestamp('2026-05-10T02:30:00.000Z'),
      });
      const after = makeOrder({
        status: 'DELIVERING',
        bannerText: 'Công ty XYZ kính viếng',
        addressText: '  23 Trần Phú  ',
        scheduledAt: new Date('2026-05-10T02:30:00.000Z'),
      });

      expect(detectDeliveringOrderChanges(before, after)).toEqual([]);
    });

    it('identifies self lastAlertMessage echo updates accurately', () => {
      const before = makeOrder({
        status: 'DELIVERING',
        lastAlertMessage: null,
      });
      const echoAfter = makeOrder({
        status: 'DELIVERING',
        lastAlertMessage: 'CHÚ Ý: Đơn 23 Trần Phú vừa được cập nhật băng chữ!',
      });
      const bannerAndAlertAfter = makeOrder({
        status: 'DELIVERING',
        bannerText: 'Băng chữ mới',
        lastAlertMessage: 'CHÚ Ý: Đơn 23 Trần Phú vừa được cập nhật băng chữ!',
      });
      const cancelledAndAlertAfter = makeOrder({
        status: 'CANCELLED',
        lastAlertMessage: 'KHẨN: Đơn 23 Trần Phú ĐÃ BỊ HỦY',
      });

      expect(isSelfAlertUpdateOnly(before, echoAfter)).toBe(true);
      expect(isSelfAlertUpdateOnly(before, bannerAndAlertAfter)).toBe(false);
      expect(isSelfAlertUpdateOnly(before, cancelledAndAlertAfter)).toBe(false);
    });
  });

  describe('skip guards & infinite-loop protection', () => {
    it('skips when before or after snapshot is missing', async () => {
      const { db } = createMockFirestore();
      const { messaging, sendSpy } = createMockMessaging();

      const resMissingBefore = await handleOrderChangedWhileDelivering(
        'order-1',
        undefined,
        makeOrder({ status: 'DELIVERING' }),
        { db, messaging },
      );
      const resMissingAfter = await handleOrderChangedWhileDelivering(
        'order-1',
        makeOrder({ status: 'DELIVERING' }),
        undefined,
        { db, messaging },
      );

      expect(resMissingBefore.reason).toBe('MISSING_SNAPSHOT');
      expect(resMissingAfter.reason).toBe('MISSING_SNAPSHOT');
      expect(sendSpy).not.toHaveBeenCalled();
    });

    it('skips when editing or cancelling an order that is still PENDING', async () => {
      const { db, orderUpdates } = createMockFirestore({
        members: { 'uid-bo': makeMember({ uid: 'uid-bo' }) },
      });
      const { messaging, sendSpy } = createMockMessaging();

      const beforePending = makeOrder({
        status: 'PENDING',
        assignedTo: null,
        bannerText: 'Băng chữ cũ',
      });
      const afterPendingEdited = makeOrder({
        status: 'PENDING',
        assignedTo: null,
        bannerText: 'Băng chữ mới',
      });
      const afterPendingCancelled = makeOrder({
        status: 'CANCELLED',
        cancelReason: 'Khách đổi ý',
      });

      const editRes = await handleOrderChangedWhileDelivering(
        'order-pending-edit',
        beforePending,
        afterPendingEdited,
        { db, messaging },
      );
      const cancelRes = await handleOrderChangedWhileDelivering(
        'order-pending-cancel',
        beforePending,
        afterPendingCancelled,
        { db, messaging },
      );

      expect(editRes).toEqual({
        action: 'SKIPPED',
        sent: false,
        alertMessageUpdated: false,
        tokenCleared: false,
        reason: 'BEFORE_NOT_DELIVERING',
      });
      expect(cancelRes.reason).toBe('BEFORE_NOT_DELIVERING');
      expect(sendSpy).not.toHaveBeenCalled();
      expect(orderUpdates).toHaveLength(0);
    });

    it.each(['DELIVERED', 'CANCELLED'] as const)(
      'skips when before.status is already %s',
      async (beforeStatus) => {
        const { db } = createMockFirestore();
        const { messaging, sendSpy } = createMockMessaging();

        const res = await handleOrderChangedWhileDelivering(
          'order-terminal',
          makeOrder({ status: beforeStatus, assignedTo: 'uid-bo' }),
          makeOrder({
            status: beforeStatus,
            assignedTo: 'uid-bo',
            bannerText: 'Sửa muộn',
          }),
          { db, messaging },
        );

        expect(res.action).toBe('SKIPPED');
        expect(res.reason).toBe('BEFORE_NOT_DELIVERING');
        expect(sendSpy).not.toHaveBeenCalled();
      },
    );

    it('skips when only lastAlertMessage changes (infinite-loop barrier)', async () => {
      const { db, orderUpdates } = createMockFirestore({
        members: { 'uid-bo': makeMember({ uid: 'uid-bo' }) },
      });
      const { messaging, sendSpy } = createMockMessaging();

      const before = makeOrder({
        status: 'DELIVERING',
        assignedTo: 'uid-bo',
        lastAlertMessage: null,
      });
      const after = makeOrder({
        status: 'DELIVERING',
        assignedTo: 'uid-bo',
        lastAlertMessage:
          'CHÚ Ý: Đơn 23 Trần Phú, Nha Trang vừa được cập nhật băng chữ!',
      });

      const res = await handleOrderChangedWhileDelivering(
        'order-loop-guard',
        before,
        after,
        { db, messaging },
      );

      expect(res).toEqual({
        action: 'SKIPPED',
        sent: false,
        alertMessageUpdated: false,
        tokenCleared: false,
        reason: 'SELF_ALERT_UPDATE_ONLY',
      });
      expect(sendSpy).not.toHaveBeenCalled();
      expect(orderUpdates).toHaveLength(0);
    });

    it('skips when DELIVERING transitions to DELIVERED or PENDING, or only non-tracked fields change', async () => {
      const { db, orderUpdates } = createMockFirestore({
        members: { 'uid-bo': makeMember({ uid: 'uid-bo' }) },
      });
      const { messaging, sendSpy } = createMockMessaging();

      const deliveringBefore = makeOrder({
        status: 'DELIVERING',
        assignedTo: 'uid-bo',
        note: 'Ghi chú cũ',
      });

      const deliveredRes = await handleOrderChangedWhileDelivering(
        'order-delivered',
        deliveringBefore,
        makeOrder({
          status: 'DELIVERED',
          assignedTo: 'uid-bo',
          podPhotoUrl: 'https://storage/pod.webp',
        }),
        { db, messaging },
      );
      const returnedRes = await handleOrderChangedWhileDelivering(
        'order-returned',
        deliveringBefore,
        makeOrder({ status: 'PENDING', assignedTo: null }),
        { db, messaging },
      );
      const noteOnlyRes = await handleOrderChangedWhileDelivering(
        'order-note-only',
        deliveringBefore,
        makeOrder({
          status: 'DELIVERING',
          assignedTo: 'uid-bo',
          note: 'Ghi chú mới không kích hoạt cảnh báo đỏ',
        }),
        { db, messaging },
      );

      expect(deliveredRes.reason).toBe('NO_RELEVANT_CHANGE');
      expect(returnedRes.reason).toBe('NO_RELEVANT_CHANGE');
      expect(noteOnlyRes.reason).toBe('NO_RELEVANT_CHANGE');
      expect(sendSpy).not.toHaveBeenCalled();
      expect(orderUpdates).toHaveLength(0);
    });
  });

  describe('updated while DELIVERING (bannerText / addressText / scheduledAt)', () => {
    it('sends high-priority red FCM and persists lastAlertMessage when bannerText is edited while delivering', async () => {
      const { db, orderUpdates } = createMockFirestore({
        members: {
          'uid-bo': makeMember({
            uid: 'uid-bo',
            fcmToken: 'token-bo',
            isActive: true,
          }),
        },
      });
      const { messaging, sendSpy } = createMockMessaging();

      const before = makeOrder({
        status: 'DELIVERING',
        assignedTo: 'uid-bo',
        bannerText: 'Công ty XYZ kính viếng',
        addressText: '23 Trần Phú, Nha Trang',
      });
      const after = makeOrder({
        status: 'DELIVERING',
        assignedTo: 'uid-bo',
        bannerText: 'Gia đình chú Bảy kính viếng',
        addressText: '23 Trần Phú, Nha Trang',
      });

      const res = await handleOrderChangedWhileDelivering(
        'order-banner-edit',
        before,
        after,
        { db, messaging },
      );

      const expectedAlert =
        'CHÚ Ý: Đơn 23 Trần Phú, Nha Trang vừa được cập nhật băng chữ ("Gia đình chú Bảy kính viếng")!';

      expect(res).toEqual({
        action: 'UPDATED_ALERT',
        sent: true,
        alertMessageUpdated: true,
        tokenCleared: false,
        reason: undefined,
      });
      expect(orderUpdates).toEqual([
        {
          orderId: 'order-banner-edit',
          payload: { lastAlertMessage: expectedAlert },
        },
      ]);
      expect(sendSpy).toHaveBeenCalledTimes(1);
      expect(sendSpy).toHaveBeenCalledWith(
        expect.objectContaining({
          token: 'token-bo',
          notification: {
            title: 'CHÚ Ý: ĐƠN ĐANG GIAO VỪA CẬP NHẬT',
            body: expectedAlert,
          },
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
          data: expect.objectContaining({
            type: 'ORDER_UPDATED_WHILE_DELIVERING',
            orderId: 'order-banner-edit',
            changedFields: 'băng chữ',
            alertMessage: expectedAlert,
          }),
        }),
      );
    });

    it('sends alert summarizing address and scheduledAt changes without banner preview', async () => {
      const { db, orderUpdates } = createMockFirestore({
        members: {
          'uid-anh': makeMember({
            uid: 'uid-anh',
            fcmToken: 'token-anh',
            isActive: true,
          }),
        },
      });
      const { messaging, sendSpy } = createMockMessaging();

      const before = makeOrder({
        status: 'DELIVERING',
        assignedTo: 'uid-anh',
        addressText: '23 Trần Phú',
        scheduledAt: makeTimestamp('2026-05-10T02:30:00.000Z'),
      });
      const after = makeOrder({
        status: 'DELIVERING',
        assignedTo: 'uid-anh',
        addressText: '88 Nguyễn Thị Minh Khai',
        scheduledAt: makeTimestamp('2026-05-10T04:00:00.000Z'),
      });

      const res = await handleOrderChangedWhileDelivering(
        'order-addr-time',
        before,
        after,
        { db, messaging },
      );

      const expectedAlert =
        'CHÚ Ý: Đơn 88 Nguyễn Thị Minh Khai vừa được cập nhật địa chỉ, giờ giao!';

      expect(res).toEqual({
        action: 'UPDATED_ALERT',
        sent: true,
        alertMessageUpdated: true,
        tokenCleared: false,
        reason: undefined,
      });
      expect(orderUpdates[0]?.payload).toEqual({
        lastAlertMessage: expectedAlert,
      });
      expect(sendSpy).toHaveBeenCalledWith(
        expect.objectContaining({
          token: 'token-anh',
          notification: expect.objectContaining({ body: expectedAlert }),
        }),
      );
    });

    it('still delivers urgent FCM even if persisting lastAlertMessage fails in Firestore', async () => {
      const { db } = createMockFirestore({
        members: { 'uid-bo': makeMember({ uid: 'uid-bo', fcmToken: 'token-bo' }) },
        failOrderUpdateIds: ['order-persist-fail'],
      });
      const { messaging, sendSpy } = createMockMessaging();

      const res = await handleOrderChangedWhileDelivering(
        'order-persist-fail',
        makeOrder({ status: 'DELIVERING', assignedTo: 'uid-bo', bannerText: 'A' }),
        makeOrder({ status: 'DELIVERING', assignedTo: 'uid-bo', bannerText: 'B' }),
        { db, messaging },
      );

      expect(res).toEqual({
        action: 'UPDATED_ALERT',
        sent: true,
        alertMessageUpdated: false,
        tokenCleared: false,
        reason: undefined,
      });
      expect(sendSpy).toHaveBeenCalledTimes(1);
    });

    it('skips redundant Firestore update when lastAlertMessage already matches', async () => {
      const { db, orderUpdates } = createMockFirestore({
        members: { 'uid-bo': makeMember({ uid: 'uid-bo', fcmToken: 'token-bo' }) },
      });
      const { messaging } = createMockMessaging();

      const expectedAlert =
        'CHÚ Ý: Đơn 23 Trần Phú, Nha Trang vừa được cập nhật băng chữ ("Băng mới")!';

      const res = await handleOrderChangedWhileDelivering(
        'order-same-alert',
        makeOrder({ status: 'DELIVERING', assignedTo: 'uid-bo', bannerText: 'Băng cũ' }),
        makeOrder({
          status: 'DELIVERING',
          assignedTo: 'uid-bo',
          bannerText: 'Băng mới',
          lastAlertMessage: expectedAlert,
        }),
        { db, messaging },
      );

      expect(res.sent).toBe(true);
      expect(res.alertMessageUpdated).toBe(false);
      expect(orderUpdates).toHaveLength(0);
    });

    it('omits empty banner detail when bannerText is cleared and targets after.assignedTo if reassigned', async () => {
      const { db, orderUpdates } = createMockFirestore({
        members: {
          'uid-bo': makeMember({ uid: 'uid-bo', fcmToken: 'token-bo' }),
          'uid-anh': makeMember({ uid: 'uid-anh', fcmToken: 'token-anh' }),
        },
      });
      const { messaging, sendSpy } = createMockMessaging();

      const res = await handleOrderChangedWhileDelivering(
        'order-clear-banner-reassigned',
        makeOrder({
          status: 'DELIVERING',
          assignedTo: 'uid-bo',
          bannerText: 'Băng chữ cũ',
        }),
        makeOrder({
          status: 'DELIVERING',
          assignedTo: 'uid-anh',
          bannerText: '   ',
        }),
        { db, messaging },
      );

      const expectedAlert =
        'CHÚ Ý: Đơn 23 Trần Phú, Nha Trang vừa được cập nhật băng chữ!';

      expect(res).toEqual({
        action: 'UPDATED_ALERT',
        sent: true,
        alertMessageUpdated: true,
        tokenCleared: false,
        reason: undefined,
      });
      expect(orderUpdates[0]?.payload).toEqual({
        lastAlertMessage: expectedAlert,
      });
      expect(sendSpy).toHaveBeenCalledWith(
        expect.objectContaining({
          token: 'token-anh',
          notification: expect.objectContaining({ body: expectedAlert }),
        }),
      );
    });
  });

  describe('cancelled while DELIVERING', () => {
    it('sends urgent cancel FCM to before.assignedTo even if after.assignedTo is cleared, and persists lastAlertMessage', async () => {
      const { db, orderUpdates } = createMockFirestore({
        members: {
          'uid-bo': makeMember({
            uid: 'uid-bo',
            fcmToken: 'token-bo',
            isActive: true,
          }),
        },
      });
      const { messaging, sendSpy } = createMockMessaging();

      const before = makeOrder({
        status: 'DELIVERING',
        assignedTo: 'uid-bo',
        addressText: '23 Trần Phú, Nha Trang',
      });
      const after = makeOrder({
        status: 'CANCELLED',
        assignedTo: null,
        addressText: '23 Trần Phú, Nha Trang',
        cancelReason: 'Khách báo đổi ngày giao sang tuần sau',
      });

      const res = await handleOrderChangedWhileDelivering(
        'order-cancel-delivering',
        before,
        after,
        { db, messaging },
      );

      const expectedAlert =
        'KHẨN: Đơn 23 Trần Phú, Nha Trang ĐÃ BỊ HỦY — Lý do: Khách báo đổi ngày giao sang tuần sau';

      expect(res).toEqual({
        action: 'CANCELLED_ALERT',
        sent: true,
        alertMessageUpdated: true,
        tokenCleared: false,
        reason: undefined,
      });
      expect(orderUpdates).toEqual([
        {
          orderId: 'order-cancel-delivering',
          payload: { lastAlertMessage: expectedAlert },
        },
      ]);
      expect(sendSpy).toHaveBeenCalledWith(
        expect.objectContaining({
          token: 'token-bo',
          notification: {
            title: 'KHẨN: ĐƠN ĐANG GIAO ĐÃ BỊ HỦY',
            body: expectedAlert,
          },
          android: expect.objectContaining({
            priority: 'high',
            notification: expect.objectContaining({
              channelId: URGENT_ALERT_CHANNEL_ID,
              priority: 'max',
              color: '#D32F2F',
            }),
          }),
          data: expect.objectContaining({
            type: 'ORDER_CANCELLED_WHILE_DELIVERING',
            orderId: 'order-cancel-delivering',
            cancelReason: 'Khách báo đổi ngày giao sang tuần sau',
          }),
        }),
      );
    });

    it('prioritizes CANCELLED_ALERT over banner changes and uses fallback address/reason when missing', async () => {
      const { db, orderUpdates } = createMockFirestore({
        members: { 'uid-bo': makeMember({ uid: 'uid-bo', fcmToken: 'token-bo' }) },
      });
      const { messaging } = createMockMessaging();

      const res = await handleOrderChangedWhileDelivering(
        'order-cancel-fallback',
        makeOrder({
          status: 'DELIVERING',
          assignedTo: 'uid-bo',
          addressText: '12 Quang Trung',
          bannerText: 'Băng cũ',
        }),
        makeOrder({
          status: 'CANCELLED',
          assignedTo: 'uid-bo',
          addressText: '',
          bannerText: 'Băng sửa cùng lúc',
          cancelReason: null,
        }),
        { db, messaging },
      );

      expect(res.action).toBe('CANCELLED_ALERT');
      expect(res.sent).toBe(true);
      expect(orderUpdates[0]?.payload).toEqual({
        lastAlertMessage:
          'KHẨN: Đơn 12 Quang Trung ĐÃ BỊ HỦY — Lý do: Không ghi lý do',
      });
    });
  });

  describe('shipper lookup & empty/expired FCM token handling', () => {
    it('persists lastAlertMessage but reports NO_ASSIGNED_SHIPPER when assignedTo is absent', async () => {
      const { db, orderUpdates } = createMockFirestore();
      const { messaging, sendSpy } = createMockMessaging();

      const res = await handleOrderChangedWhileDelivering(
        'order-unassigned-delivering',
        makeOrder({ status: 'DELIVERING', assignedTo: null, bannerText: 'Cũ' }),
        makeOrder({ status: 'DELIVERING', assignedTo: null, bannerText: 'Mới' }),
        { db, messaging },
      );

      expect(res).toEqual({
        action: 'UPDATED_ALERT',
        sent: false,
        alertMessageUpdated: true,
        tokenCleared: false,
        reason: 'NO_ASSIGNED_SHIPPER',
      });
      expect(orderUpdates).toHaveLength(1);
      expect(sendSpy).not.toHaveBeenCalled();
    });

    it('reports ASSIGNEE_NOT_FOUND or ASSIGNEE_INACTIVE while still persisting lastAlertMessage', async () => {
      const { db, orderUpdates } = createMockFirestore({
        members: {
          'uid-inactive': makeMember({ uid: 'uid-inactive', isActive: false }),
        },
      });
      const { messaging, sendSpy } = createMockMessaging();

      const notFoundRes = await handleOrderChangedWhileDelivering(
        'order-missing-shipper',
        makeOrder({ status: 'DELIVERING', assignedTo: 'uid-ghost', bannerText: 'A' }),
        makeOrder({ status: 'DELIVERING', assignedTo: 'uid-ghost', bannerText: 'B' }),
        { db, messaging },
      );
      const inactiveRes = await handleOrderChangedWhileDelivering(
        'order-inactive-shipper',
        makeOrder({
          status: 'DELIVERING',
          assignedTo: 'uid-inactive',
          bannerText: 'A',
        }),
        makeOrder({
          status: 'DELIVERING',
          assignedTo: 'uid-inactive',
          bannerText: 'B',
        }),
        { db, messaging },
      );

      expect(notFoundRes.reason).toBe('ASSIGNEE_NOT_FOUND');
      expect(notFoundRes.alertMessageUpdated).toBe(true);
      expect(inactiveRes.reason).toBe('ASSIGNEE_INACTIVE');
      expect(inactiveRes.alertMessageUpdated).toBe(true);
      expect(orderUpdates).toHaveLength(2);
      expect(sendSpy).not.toHaveBeenCalled();
    });

    it('handles empty fcmToken on assigned shipper without throwing and still updates lastAlertMessage', async () => {
      const { db, orderUpdates, memberUpdates } = createMockFirestore({
        members: {
          'uid-bo': makeMember({ uid: 'uid-bo', fcmToken: '', isActive: true }),
        },
      });
      const { messaging, sendSpy } = createMockMessaging();

      const res = await handleOrderChangedWhileDelivering(
        'order-empty-shipper-token',
        makeOrder({ status: 'DELIVERING', assignedTo: 'uid-bo' }),
        makeOrder({
          status: 'CANCELLED',
          assignedTo: 'uid-bo',
          cancelReason: 'Hủy gấp',
        }),
        { db, messaging },
      );

      expect(res).toEqual({
        action: 'CANCELLED_ALERT',
        sent: false,
        alertMessageUpdated: true,
        tokenCleared: false,
        reason: 'EMPTY_TOKEN',
      });
      expect(orderUpdates).toHaveLength(1);
      expect(memberUpdates).toHaveLength(0);
      expect(sendSpy).not.toHaveBeenCalled();
    });

    it('clears expired fcmToken on assigned shipper while still updating lastAlertMessage', async () => {
      const { db, orderUpdates, memberUpdates, getStoredMember } =
        createMockFirestore({
          members: {
            'uid-bo': makeMember({
              uid: 'uid-bo',
              fcmToken: 'expired-shipper-token',
              isActive: true,
            }),
          },
        });
      const { messaging, sendSpy } = createMockMessaging();
      sendSpy.mockRejectedValueOnce(
        createFcmError('messaging/registration-token-not-registered'),
      );

      const res = await handleOrderChangedWhileDelivering(
        'order-expired-shipper-token',
        makeOrder({ status: 'DELIVERING', assignedTo: 'uid-bo', bannerText: 'Cũ' }),
        makeOrder({ status: 'DELIVERING', assignedTo: 'uid-bo', bannerText: 'Mới' }),
        { db, messaging },
      );

      expect(res).toEqual({
        action: 'UPDATED_ALERT',
        sent: false,
        alertMessageUpdated: true,
        tokenCleared: true,
        reason: 'messaging/registration-token-not-registered',
      });
      expect(orderUpdates).toHaveLength(1);
      expect(memberUpdates).toEqual([
        { uid: 'uid-bo', payload: { fcmToken: null } },
      ]);
      expect(getStoredMember('uid-bo')?.fcmToken).toBeNull();
    });

    it('preserves fcmToken on transient FCM error and falls back to after.assignedTo on cancel when before.assignedTo is null', async () => {
      const { db, orderUpdates, memberUpdates, getStoredMember } =
        createMockFirestore({
          members: {
            'uid-anh': makeMember({
              uid: 'uid-anh',
              fcmToken: 'healthy-anh-token',
              isActive: true,
            }),
          },
        });
      const { messaging, sendSpy } = createMockMessaging();
      sendSpy.mockRejectedValueOnce(
        createFcmError('messaging/server-unavailable'),
      );

      const res = await handleOrderChangedWhileDelivering(
        'order-transient-fcm-error',
        makeOrder({ status: 'DELIVERING', assignedTo: null }),
        makeOrder({
          status: 'CANCELLED',
          assignedTo: 'uid-anh',
          cancelReason: 'Hủy đơn',
        }),
        { db, messaging },
      );

      expect(res).toEqual({
        action: 'CANCELLED_ALERT',
        sent: false,
        alertMessageUpdated: true,
        tokenCleared: false,
        reason: 'messaging/server-unavailable',
      });
      expect(orderUpdates).toHaveLength(1);
      expect(memberUpdates).toHaveLength(0);
      expect(getStoredMember('uid-anh')?.fcmToken).toBe('healthy-anh-token');
    });
  });
});
