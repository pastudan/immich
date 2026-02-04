<script lang="ts">
  import { goto } from '$app/navigation';
  import QRCode from '$lib/components/shared-components/qrcode.svelte';
  import { Route } from '$lib/route';
  import { handleCreateUserAdmin } from '$lib/services/user-admin.service';
  import { userInteraction } from '$lib/stores/user.svelte';
  import { ByteUnit, convertToBytes } from '$lib/utils/byte-units';
  import { copyToClipboard } from '$lib/utils';
  import { handleError } from '$lib/utils/handle-error';
  import {
    enrollUserHeadfwdAdmin,
    getUserHeadfwdAdmin,
    type HeadfwdStatusResponseDto,
    type UserAdminCreateDto,
  } from '@immich/sdk';
  import {
    Button,
    Field,
    HelperText,
    HStack,
    Icon,
    IconButton,
    Input,
    Modal,
    ModalBody,
    ModalFooter,
    Stack,
    Switch,
    Text,
  } from '@immich/ui';
  import { mdiCheckCircle, mdiContentCopy, mdiQrcode, mdiTimerSand } from '@mdi/js';
  import { onDestroy } from 'svelte';
  import { t } from 'svelte-i18n';

  type Props = {
    onClose: () => void;
  };

  let { onClose }: Props = $props();

  let step = $state<'form' | 'qr' | 'success'>('form');
  let isSubmitting = $state(false);
  let pollError = $state(false);

  let email = $state('');
  let name = $state('');
  let isAdmin = $state(false);
  let quotaSize: string | undefined = $state();

  let qrPayload = $state('');
  let userId = $state<string | null>(null);
  let devices = $state<HeadfwdStatusResponseDto['devices']>([]);
  let modalWidth = $state(0);

  let pollTimer: ReturnType<typeof setInterval> | null = null;

  let quotaSizeInBytes = $derived(quotaSize === null ? null : convertToBytes(Number(quotaSize), ByteUnit.GiB));
  let quotaSizeWarning = $derived(
    quotaSizeInBytes && userInteraction.serverInfo && quotaSizeInBytes > userInteraction.serverInfo.diskSizeRaw,
  );

  const isFormValid = $derived(email.length > 0 && name.length > 0 && !isSubmitting);

  const stopPolling = () => {
    if (pollTimer) {
      clearInterval(pollTimer);
      pollTimer = null;
    }
  };

  const pollStatus = async () => {
    if (!userId) {
      return;
    }

    try {
      const status = await getUserHeadfwdAdmin({ id: userId });
      devices = status.devices ?? [];
      pollError = false;

      if (devices.length > 0) {
        step = 'success';
        stopPolling();
      }
    } catch (error) {
      if (!pollError) {
        handleError(error, $t('errors.unable_to_fetch_headfwd_status'));
        pollError = true;
      }
    }
  };

  const startPolling = async () => {
    await pollStatus();

    if (!pollTimer) {
      pollTimer = setInterval(pollStatus, 3000);
    }
  };

  const handleClose = () => {
    stopPolling();
    onClose();
  };

  const handleSubmit = async () => {
    if (!isFormValid) {
      return;
    }

    isSubmitting = true;

    const userPayload = {
      email,
      name,
      isAdmin,
      quotaSizeInBytes,
    } as UserAdminCreateDto;

    const user = await handleCreateUserAdmin(userPayload);
    if (!user) {
      isSubmitting = false;
      return;
    }

    userId = user.id;

    try {
      const enrollment = await enrollUserHeadfwdAdmin({ id: user.id, headfwdEnrollDto: {} });
      qrPayload = enrollment.qrPayload;
      step = 'qr';
      await startPolling();
    } catch (error) {
      handleError(error, $t('errors.unable_to_enroll_headfwd'));
    } finally {
      isSubmitting = false;
    }
  };

  const goToUser = async () => {
    if (!userId) {
      return;
    }

    stopPolling();
    await goto(Route.viewUser({ id: userId }));
    onClose();
  };

  onDestroy(() => stopPolling());
</script>

<Modal title={$t('add_via_qr')} icon={mdiQrcode} onClose={handleClose} size="medium">
  <ModalBody>
    {#if step === 'form'}
      <Stack gap={4}>
        <Field label={$t('email')} required>
          <Input bind:value={email} type="email" />
        </Field>

        <Field label={$t('name')} required>
          <Input bind:value={name} />
        </Field>

        <Field label={$t('admin.quota_size_gib')}>
          <Input bind:value={quotaSize} type="number" placeholder={$t('unlimited')} min="0" step="1" />
          {#if quotaSizeWarning}
            <HelperText color="danger">{$t('errors.quota_higher_than_disk_size')}</HelperText>
          {/if}
        </Field>

        <Field label={$t('admin.admin_user')}>
          <Switch bind:checked={isAdmin} />
        </Field>
      </Stack>
    {:else}
      <Text size="small" class="mb-2">{$t('scan_to_enroll')}</Text>
      <div class="w-full py-2 px-8">
        <div bind:clientWidth={modalWidth} class="w-full">
          <QRCode value={qrPayload} width={modalWidth} />
        </div>
      </div>

      <HStack class="w-full pt-3" gap={1}>
        <Input bind:value={qrPayload} disabled class="flex flex-row" />
        <div>
          <IconButton
            variant="ghost"
            shape="round"
            color="secondary"
            icon={mdiContentCopy}
            onclick={() => (qrPayload ? copyToClipboard(qrPayload) : '')}
            aria-label={$t('copy_link_to_clipboard')}
          />
        </div>
      </HStack>

      <div class="mt-4">
        {#if step === 'success'}
          <HStack gap={2}>
            <Icon icon={mdiCheckCircle} class="text-success" size="1.25rem" />
            <Text>{$t('device_enrolled')}</Text>
          </HStack>
        {:else}
          <HStack gap={2}>
            <Icon icon={mdiTimerSand} class="text-immich-primary" size="1.25rem" />
            <Text>{$t('waiting_for_device')}</Text>
          </HStack>
        {/if}
      </div>

      {#if devices.length > 0}
        <div class="mt-4">
          <Text size="small" color="muted">{$t('headfwd_devices')}</Text>
          <Stack gap={2} class="mt-2">
            {#each devices as device (device.deviceId)}
              <div class="rounded-lg border border-immich-dark-gray/10 dark:border-immich-dark-gray/40 p-3">
                <Text class="font-medium">{device.deviceName ?? device.deviceId}</Text>
                {#if device.deviceOS || device.deviceType}
                  <Text size="small" color="muted">
                    {[device.deviceOS, device.deviceType].filter(Boolean).join(' • ')}
                  </Text>
                {/if}
              </div>
            {/each}
          </Stack>
        </div>
      {/if}
    {/if}
  </ModalBody>

  <ModalFooter>
    <HStack fullWidth>
      {#if step === 'form'}
        <Button shape="round" color="secondary" onclick={handleClose} fullWidth>
          {$t('cancel')}
        </Button>
        <Button shape="round" onclick={handleSubmit} loading={isSubmitting} disabled={!isFormValid} fullWidth>
          {$t('add_via_qr')}
        </Button>
      {:else if step === 'success'}
        <Button shape="round" color="secondary" onclick={handleClose} fullWidth>
          {$t('done')}
        </Button>
        <Button shape="round" onclick={goToUser} fullWidth>
          {$t('view_user')}
        </Button>
      {:else}
        <Button shape="round" color="secondary" onclick={handleClose} fullWidth>
          {$t('close')}
        </Button>
      {/if}
    </HStack>
  </ModalFooter>
</Modal>
