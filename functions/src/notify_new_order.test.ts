import { beforeEach, describe, expect, it } from 'vitest';
import {
  FAMILY_SHIPPERS_TOPIC,
  NEW_ORDER_CHANNEL_ID,
} from './constants';
import { handleNewOrder } from './notify_new_order';
import {
  createFcmError,
  createMockFirestore,
  createMockMessaging,
  makeMember,
  makeOrder,
  silenceLogger,
} from '../test/firebase_mocks';

describe('handleNewOrder (notifyNewOrder)', () => {
  const fixedNow = new Date('2026-05-10T01:00:00.000Z'); // 08:00 Asia/Ho_Chi_Minh

  beforeEach(() => {
    silenceLogger();
  });

  describe('skip guards', () => {
    it('skips when order snapshot data is missing', async () => {
      const { db } = createMockFirestore();
      const { messaging, sendSpy } = createMockMessaging();

      const res = await handleNewOrder('order-empty', undefined, {
        db,
        messaging,
        now: fixedNow,
      });

      expect(res).toEqual({
        mode: 'SKIPPED',
        sentCount: 0,
        clearedTokenUids: [],
        reason: 'EMPTY_ORDER',
      });
      expect(sendSpy).not.toHaveBeenCalled();
    });

    it.each(['DELIVERING', 'DELIVERED', 'CANCELLED'] as const)(
      'skips when newly created order has non-PENDING status (%s)',
      async (status) => {
        const { db } = createMockFirestore();
        const { messaging, sendSpy } = createMockMessaging();

        const res = await handleNewOrder(
          'order-non-pending',
          makeOrder({ status }),
          { db, messaging, now: fixedNow },
        );

        expect(res).toEqual({
          mode: 'SKIPPED',
          sentCount: 0,
          clearedTokenUids: [],
          reason: 'NON_PENDING_ORDER',
        });
        expect(sendSpy).not.toHaveBeenCalled();
      },
    );
    it('proceeds when order status is omitted (undefined) and trims padded assignedTo/createdBy', async () => {
      const { db } = createMockFirestore({
        members: {
          'uid-bo': makeMember({
            uid: 'uid-bo',
            fcmToken: 'token-bo',
            isActive: true,
          }),
        },
      });
      const { messaging, sendSpy } = createMockMessaging();

      const res = await handleNewOrder(
        'order-no-status',
        makeOrder({
          status: undefined,
          createdBy: '  uid-tin  ',
          assignedTo: '  uid-bo  ',
        }),
        { db, messaging, now: fixedNow },
      );

      expect(res).toEqual({
        mode: 'ASSIGNED_MEMBER',
        sentCount: 1,
        clearedTokenUids: [],
        reason: undefined,
      });
      expect(sendSpy).toHaveBeenCalledWith(
        expect.objectContaining({ token: 'token-bo' }),
      );
    });
  });

  describe('assigned orders (assignedTo is set)', () => {
    it('sends FCM directly to the assigned active member with flower type, time, address, and banner', async () => {
      const { db } = createMockFirestore({
        members: {
          'uid-bo': makeMember({
            uid: 'uid-bo',
            displayName: 'Bố',
            fcmToken: 'token-bo',
            isActive: true,
          }),
          'uid-anh': makeMember({
            uid: 'uid-anh',
            displayName: 'Anh',
            fcmToken: 'token-anh',
            isActive: true,
          }),
        },
      });
      const { messaging, sendSpy } = createMockMessaging();

      const res = await handleNewOrder(
        'order-assigned-1',
        makeOrder({
          createdBy: 'uid-tin',
          assignedTo: 'uid-bo',
          flowerType: 'WREATH',
          bannerText: 'Gia đình anh A kính viếng',
          addressText: '23 Trần Phú, Nha Trang',
          deliveryTimeMode: 'IN_15M',
        }),
        { db, messaging, now: fixedNow },
      );

      expect(res).toEqual({
        mode: 'ASSIGNED_MEMBER',
        sentCount: 1,
        clearedTokenUids: [],
        reason: undefined,
      });
      expect(sendSpy).toHaveBeenCalledTimes(1);
      expect(sendSpy).toHaveBeenCalledWith(
        expect.objectContaining({
          token: 'token-bo',
          notification: {
            title: 'Đơn mới: Vòng hoa lớn • Giao trong 15 phút (09:30)',
            body: 'Địa chỉ: 23 Trần Phú, Nha Trang\nBăng chữ: "Gia đình anh A kính viếng"',
          },
          android: expect.objectContaining({
            priority: 'high',
            notification: expect.objectContaining({
              channelId: NEW_ORDER_CHANNEL_ID,
            }),
          }),
          data: expect.objectContaining({
            type: 'NEW_ORDER',
            orderId: 'order-assigned-1',
            flowerType: 'WREATH',
          }),
        }),
      );
    });

    it('skips when assignedTo equals createdBy', async () => {
      const { db, getMemberSpy } = createMockFirestore({
        members: { 'uid-tin': makeMember({ uid: 'uid-tin' }) },
      });
      const { messaging, sendSpy } = createMockMessaging();

      const res = await handleNewOrder(
        'order-self',
        makeOrder({ createdBy: 'uid-tin', assignedTo: 'uid-tin' }),
        { db, messaging, now: fixedNow },
      );

      expect(res).toEqual({
        mode: 'SKIPPED',
        sentCount: 0,
        clearedTokenUids: [],
        reason: 'ASSIGNEE_IS_CREATOR',
      });
      expect(getMemberSpy).not.toHaveBeenCalled();
      expect(sendSpy).not.toHaveBeenCalled();
    });

    it('skips when assigned member does not exist', async () => {
      const { db } = createMockFirestore({ members: {} });
      const { messaging, sendSpy } = createMockMessaging();

      const res = await handleNewOrder(
        'order-missing-assignee',
        makeOrder({ createdBy: 'uid-tin', assignedTo: 'uid-unknown' }),
        { db, messaging, now: fixedNow },
      );

      expect(res).toEqual({
        mode: 'SKIPPED',
        sentCount: 0,
        clearedTokenUids: [],
        reason: 'ASSIGNEE_NOT_FOUND',
      });
      expect(sendSpy).not.toHaveBeenCalled();
    });

    it('skips when assigned member is inactive', async () => {
      const { db } = createMockFirestore({
        members: {
          'uid-bo': makeMember({ uid: 'uid-bo', isActive: false }),
        },
      });
      const { messaging, sendSpy } = createMockMessaging();

      const res = await handleNewOrder(
        'order-inactive-assignee',
        makeOrder({ createdBy: 'uid-tin', assignedTo: 'uid-bo' }),
        { db, messaging, now: fixedNow },
      );

      expect(res).toEqual({
        mode: 'SKIPPED',
        sentCount: 0,
        clearedTokenUids: [],
        reason: 'ASSIGNEE_INACTIVE',
      });
      expect(sendSpy).not.toHaveBeenCalled();
    });

    it('handles empty/whitespace fcmToken on assigned member without sending', async () => {
      const { db, memberUpdates } = createMockFirestore({
        members: {
          'uid-bo': makeMember({ uid: 'uid-bo', fcmToken: '   ', isActive: true }),
        },
      });
      const { messaging, sendSpy } = createMockMessaging();

      const res = await handleNewOrder(
        'order-empty-token',
        makeOrder({ createdBy: 'uid-tin', assignedTo: 'uid-bo' }),
        { db, messaging, now: fixedNow },
      );

      expect(res).toEqual({
        mode: 'ASSIGNED_MEMBER',
        sentCount: 0,
        clearedTokenUids: [],
        reason: 'EMPTY_TOKEN',
      });
      expect(sendSpy).not.toHaveBeenCalled();
      expect(memberUpdates).toHaveLength(0);
    });

    it('clears expired fcmToken on assigned member when FCM returns registration-token-not-registered', async () => {
      const { db, memberUpdates, getStoredMember } = createMockFirestore({
        members: {
          'uid-bo': makeMember({
            uid: 'uid-bo',
            fcmToken: 'expired-token-bo',
            isActive: true,
          }),
        },
      });
      const { messaging, sendSpy } = createMockMessaging();
      sendSpy.mockRejectedValueOnce(
        createFcmError('messaging/registration-token-not-registered'),
      );

      const res = await handleNewOrder(
        'order-expired-token',
        makeOrder({ createdBy: 'uid-tin', assignedTo: 'uid-bo' }),
        { db, messaging, now: fixedNow },
      );

      expect(res).toEqual({
        mode: 'ASSIGNED_MEMBER',
        sentCount: 0,
        clearedTokenUids: ['uid-bo'],
        reason: 'messaging/registration-token-not-registered',
      });
      expect(memberUpdates).toEqual([
        { uid: 'uid-bo', payload: { fcmToken: null } },
      ]);
      expect(getStoredMember('uid-bo')?.fcmToken).toBeNull();
    });
  });

  describe('unassigned orders (broadcast to active family members excluding creator)', () => {
    it('sends to all active members except creator and ignores inactive members', async () => {
      const { db } = createMockFirestore({
        members: {
          'uid-tin': makeMember({
            uid: 'uid-tin',
            fcmToken: 'token-tin',
            isActive: true,
          }),
          'uid-bo': makeMember({
            uid: 'uid-bo',
            fcmToken: 'token-bo',
            isActive: true,
          }),
          'uid-anh': makeMember({
            uid: 'uid-anh',
            fcmToken: 'token-anh',
            isActive: true,
          }),
          'uid-me': makeMember({
            uid: 'uid-me',
            fcmToken: 'token-me',
            isActive: false,
          }),
        },
      });
      const { messaging, sendSpy } = createMockMessaging();

      const res = await handleNewOrder(
        'order-broadcast-1',
        makeOrder({ createdBy: 'uid-tin', assignedTo: null }),
        { db, messaging, now: fixedNow },
      );

      expect(res).toEqual({
        mode: 'ACTIVE_MEMBERS',
        sentCount: 2,
        clearedTokenUids: [],
      });
      const sentTokens = sendSpy.mock.calls.map(
        (call) => (call[0] as { token: string }).token,
      );
      expect(sentTokens).toEqual(['token-bo', 'token-anh']);
    });

    it('deduplicates tokens and excludes creator device token even when shared by another account', async () => {
      const { db } = createMockFirestore({
        members: {
          'uid-tin': makeMember({
            uid: 'uid-tin',
            fcmToken: 'shared-creator-phone-token',
            isActive: true,
          }),
          'uid-alt': makeMember({
            uid: 'uid-alt',
            fcmToken: 'shared-creator-phone-token',
            isActive: true,
          }),
          'uid-bo': makeMember({
            uid: 'uid-bo',
            fcmToken: 'token-bo',
            isActive: true,
          }),
          'uid-bo-backup': makeMember({
            uid: 'uid-bo-backup',
            fcmToken: 'token-bo',
            isActive: true,
          }),
        },
      });
      const { messaging, sendSpy } = createMockMessaging();

      const res = await handleNewOrder(
        'order-dedup',
        makeOrder({ createdBy: 'uid-tin', assignedTo: null }),
        { db, messaging, now: fixedNow },
      );

      expect(res).toEqual({
        mode: 'ACTIVE_MEMBERS',
        sentCount: 1,
        clearedTokenUids: [],
      });
      expect(sendSpy).toHaveBeenCalledTimes(1);
      expect(sendSpy).toHaveBeenCalledWith(
        expect.objectContaining({ token: 'token-bo' }),
      );
    });

    it('skips when creator is the only active member', async () => {
      const { db } = createMockFirestore({
        members: {
          'uid-tin': makeMember({
            uid: 'uid-tin',
            fcmToken: 'token-tin',
            isActive: true,
          }),
        },
      });
      const { messaging, sendSpy } = createMockMessaging();

      const res = await handleNewOrder(
        'order-solo-creator',
        makeOrder({ createdBy: 'uid-tin', assignedTo: null }),
        { db, messaging, now: fixedNow },
      );

      expect(res).toEqual({
        mode: 'SKIPPED',
        sentCount: 0,
        clearedTokenUids: [],
        reason: 'NO_OTHER_ACTIVE_MEMBERS',
      });
      expect(sendSpy).not.toHaveBeenCalled();
    });

    it('falls back to family_shippers topic when no active members exist and createdBy is missing', async () => {
      const { db } = createMockFirestore({ members: {} });
      const { messaging, sendSpy } = createMockMessaging();

      const res = await handleNewOrder(
        'order-topic-no-members',
        makeOrder({ createdBy: undefined, assignedTo: null }),
        { db, messaging, now: fixedNow },
      );

      expect(res).toEqual({
        mode: 'TOPIC_FALLBACK',
        sentCount: 1,
        clearedTokenUids: [],
      });
      expect(sendSpy).toHaveBeenCalledWith(
        expect.objectContaining({ topic: FAMILY_SHIPPERS_TOPIC }),
      );
    });

    it('falls back to family_shippers topic when active recipients all have empty/null tokens', async () => {
      const { db } = createMockFirestore({
        members: {
          'uid-tin': makeMember({
            uid: 'uid-tin',
            fcmToken: 'token-tin',
            isActive: true,
          }),
          'uid-bo': makeMember({
            uid: 'uid-bo',
            fcmToken: null,
            isActive: true,
          }),
          'uid-anh': makeMember({
            uid: 'uid-anh',
            fcmToken: '   ',
            isActive: true,
          }),
        },
      });
      const { messaging, sendSpy } = createMockMessaging();

      const res = await handleNewOrder(
        'order-topic-empty-tokens',
        makeOrder({ createdBy: 'uid-tin', assignedTo: null }),
        { db, messaging, now: fixedNow },
      );

      expect(res).toEqual({
        mode: 'TOPIC_FALLBACK',
        sentCount: 1,
        clearedTokenUids: [],
        reason: 'NO_VALID_MEMBER_TOKENS',
      });
      expect(sendSpy).toHaveBeenCalledTimes(1);
      expect(sendSpy).toHaveBeenCalledWith(
        expect.objectContaining({ topic: FAMILY_SHIPPERS_TOPIC }),
      );
    });

    it('handles mixed delivery outcomes: clears only expired tokens while keeping healthy ones', async () => {
      const { db, memberUpdates } = createMockFirestore({
        members: {
          'uid-tin': makeMember({
            uid: 'uid-tin',
            fcmToken: 'token-tin',
            isActive: true,
          }),
          'uid-bo': makeMember({
            uid: 'uid-bo',
            fcmToken: 'token-bo-valid',
            isActive: true,
          }),
          'uid-anh': makeMember({
            uid: 'uid-anh',
            fcmToken: 'token-anh-expired',
            isActive: true,
          }),
          'uid-em': makeMember({
            uid: 'uid-em',
            fcmToken: 'token-em-transient-fail',
            isActive: true,
          }),
        },
      });
      const { messaging, sendSpy } = createMockMessaging();
      sendSpy.mockImplementation(async (message: { token?: string }) => {
        if (message.token === 'token-anh-expired') {
          throw createFcmError('messaging/invalid-registration-token', true);
        }
        if (message.token === 'token-em-transient-fail') {
          throw createFcmError('messaging/internal-error');
        }
        return 'projects/test/messages/ok';
      });

      const res = await handleNewOrder(
        'order-mixed-results',
        makeOrder({ createdBy: 'uid-tin', assignedTo: null }),
        { db, messaging, now: fixedNow },
      );

      expect(res).toEqual({
        mode: 'ACTIVE_MEMBERS',
        sentCount: 1,
        clearedTokenUids: ['uid-anh'],
      });
      expect(memberUpdates).toEqual([
        { uid: 'uid-anh', payload: { fcmToken: null } },
      ]);
    });

    it('treats whitespace-only assignedTo as unassigned and returns sentCount 0 if topic fallback fails', async () => {
      const { db, getMemberSpy } = createMockFirestore({
        members: {
          'uid-bo': makeMember({ uid: 'uid-bo', fcmToken: null, isActive: true }),
        },
      });
      const { messaging, sendSpy } = createMockMessaging();
      sendSpy.mockRejectedValueOnce(createFcmError('messaging/internal-error'));

      const res = await handleNewOrder(
        'order-whitespace-assignee-topic-fail',
        makeOrder({ createdBy: 'uid-tin', assignedTo: '   ' }),
        { db, messaging, now: fixedNow },
      );

      expect(getMemberSpy).not.toHaveBeenCalled();
      expect(res).toEqual({
        mode: 'TOPIC_FALLBACK',
        sentCount: 0,
        clearedTokenUids: [],
        reason: 'NO_VALID_MEMBER_TOKENS',
      });
    });
  });
});
