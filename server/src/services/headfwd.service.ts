import { BadRequestException, Injectable } from '@nestjs/common';
import { DateTime } from 'luxon';
import { execFile as execFileCallback } from 'node:child_process';
import { promisify } from 'node:util';
import { Request } from 'express';
import {
  HeadfwdClaimDto,
  HeadfwdClaimResponseDto,
  HeadfwdEnrollDto,
  HeadfwdEnrollResponseDto,
  HeadfwdStatusResponseDto,
  mapHeadfwdDevice,
} from 'src/dtos/headfwd.dto';
import { UserMetadataKey } from 'src/enum';
import { BaseService } from 'src/services/base.service';
import { HeadfwdDeviceBinding, HeadfwdMetadata, HeadfwdPendingEnrollment, UserMetadataItem } from 'src/types';

const execFile = promisify(execFileCallback);

const DEFAULT_HEADSCALE_URL = 'http://headscale:8080';
const DEFAULT_ENROLL_TTL_SECONDS = 300;
const DEFAULT_HEADSCALE_USER = 'default';

interface HeadscaleAdapter {
  ensureHeadscaleUser(userName: string): Promise<string>;
  createPreauthKey(headscaleUserId: string, expiresAt: Date): Promise<string>;
  resolveLoginServer(): string;
}

class HeadscaleHttpAdapter implements HeadscaleAdapter {
  constructor(
    private logger: { warn: (message: string) => void },
    private headscaleUrl: string,
    private apiKey: string,
    private loginServer?: string,
  ) {}

  async ensureHeadscaleUser(userName: string): Promise<string> {
    const user = userName.trim();
    if (!user) {
      throw new Error('Headscale user name is required');
    }

    try {
      const response = await this.request(`/api/v1/user?name=${encodeURIComponent(user)}`);
      const users = response?.users ?? response?.user ?? response?.items;
      if (Array.isArray(users) && users.length > 0) {
        return user;
      }
    } catch (error) {
      this.logger.warn(`Headscale user lookup failed, attempting create: ${error}`);
    }

    try {
      await this.request('/api/v1/user', {
        method: 'POST',
        body: JSON.stringify({ name: user }),
      });
    } catch (error) {
      this.logger.warn(`Headscale user create failed, continuing: ${error}`);
    }

    return user;
  }

  async createPreauthKey(headscaleUserId: string, expiresAt: Date): Promise<string> {
    const payload = {
      user: headscaleUserId,
      reusable: true,
      ephemeral: false,
      expiration: expiresAt.toISOString(),
    };

    const response = await this.request('/api/v1/preauthkey', {
      method: 'POST',
      body: JSON.stringify(payload),
    });

    const key =
      response?.preAuthKey?.key || response?.preauthKey?.key || response?.preAuthKey?.key?.toString?.() || response?.key;

    if (!key || typeof key !== 'string') {
      throw new Error('Headscale API response missing preauth key');
    }

    return key;
  }

  resolveLoginServer(): string {
    return (this.loginServer || this.headscaleUrl).replace(/\/$/, '');
  }

  private async request(path: string, options: RequestInit = {}): Promise<any> {
    const url = `${this.headscaleUrl.replace(/\/$/, '')}${path}`;
    const response = await fetch(url, {
      ...options,
      headers: {
        Authorization: `Bearer ${this.apiKey}`,
        'Content-Type': 'application/json',
        ...(options.headers || {}),
      },
    });

    if (!response.ok) {
      const text = await response.text();
      throw new Error(`Headscale API request failed (${response.status}): ${text}`);
    }

    return response.json().catch(() => ({}));
  }
}

class HeadscaleCliAdapter implements HeadscaleAdapter {
  constructor(
    private logger: { warn: (message: string) => void },
    private loginServer?: string,
  ) {}

  async ensureHeadscaleUser(userName: string): Promise<string> {
    const user = userName.trim();
    if (!user) {
      throw new Error('Headscale user name is required');
    }

    try {
      await execFile('headscale', ['users', 'create', user]);
    } catch (error: any) {
      this.logger.warn(`Headscale user create failed or already exists: ${error?.message || error}`);
    }

    return user;
  }

  async createPreauthKey(headscaleUserId: string, expiresAt: Date): Promise<string> {
    const durationSeconds = Math.max(1, Math.floor((expiresAt.getTime() - Date.now()) / 1000));
    const args = ['preauthkeys', 'create', '--user', headscaleUserId, '--reusable', '--expiration', `${durationSeconds}s`];

    try {
      const { stdout } = await execFile('headscale', [...args, '--output', 'json']);
      const parsed = JSON.parse(stdout);
      const key = parsed?.key || parsed?.preAuthKey?.key || parsed?.preauthKey?.key;
      if (key && typeof key === 'string') {
        return key;
      }
    } catch (error: any) {
      this.logger.warn(`Headscale preauth key JSON parse failed, retrying: ${error?.message || error}`);
    }

    const { stdout } = await execFile('headscale', args);
    const match = stdout.match(/nodekey:[a-z0-9]+/i);
    if (!match) {
      throw new Error('Headscale CLI output missing preauth key');
    }

    return match[0];
  }

  resolveLoginServer(): string {
    return (this.loginServer || DEFAULT_HEADSCALE_URL).replace(/\/$/, '');
  }
}

@Injectable()
export class HeadfwdService extends BaseService {
  private headscaleAdapter: HeadscaleAdapter | null = null;

  async enroll(
    userId: string,
    dto: HeadfwdEnrollDto,
    request: Request,
  ): Promise<HeadfwdEnrollResponseDto> {
    const user = await this.userRepository.get(userId, {});
    if (!user) {
      throw new BadRequestException('User not found');
    }

    const { headscaleUser, enrollTtlSeconds } = this.getHeadfwdConfig();
    const adapter = this.getHeadscaleAdapter();
    const headscaleLoginServer = adapter.resolveLoginServer();
    const expiresAt = DateTime.now().plus({ seconds: enrollTtlSeconds }).toJSDate();
    const headscaleUserId = await adapter.ensureHeadscaleUser(headscaleUser || user.email || user.id);
    const preauthKey = await adapter.createPreauthKey(headscaleUserId, expiresAt);

    const enrollToken = this.cryptoRepository.randomBytesAsText(32);
    const tokenHash = this.cryptoRepository.hashSha256(enrollToken);

    const metadata = await this.userRepository.getMetadata(userId);
    const headfwdMetadata = this.normalizeHeadfwdMetadata(metadata, {
      tokenHash,
      expiresAt: expiresAt.toISOString(),
      preauthKey,
      loginServer: headscaleLoginServer,
    });

    await this.userRepository.upsertMetadata(userId, {
      key: UserMetadataKey.Headfwd,
      value: headfwdMetadata,
    });

    const baseUrl = await this.resolveBaseUrl(request);
    const qrPayload = JSON.stringify({
      v: 1,
      type: 'headfwd/immich-enroll',
      immich: { baseUrl },
      headscale: { loginServer: headscaleLoginServer, preauthKey },
      enrollToken,
      expiresAt: expiresAt.toISOString(),
      deviceName: dto.deviceName,
    });

    return {
      userId,
      qrPayload,
      expiresAt: expiresAt.toISOString(),
      loginServer: headscaleLoginServer,
    };
  }

  async getStatus(userId: string): Promise<HeadfwdStatusResponseDto> {
    const user = await this.userRepository.get(userId, {});
    if (!user) {
      throw new BadRequestException('User not found');
    }

    const metadata = await this.userRepository.getMetadata(userId);
    const headfwd = this.normalizeHeadfwdMetadata(metadata);

    if (headfwd.pendingEnrollment) {
      const expiresAt = DateTime.fromISO(headfwd.pendingEnrollment.expiresAt);
      if (!expiresAt.isValid || expiresAt < DateTime.now()) {
        headfwd.pendingEnrollment = undefined;
        await this.userRepository.upsertMetadata(userId, {
          key: UserMetadataKey.Headfwd,
          value: headfwd,
        });
      }
    }

    return {
      devices: headfwd.devices.map(mapHeadfwdDevice),
      pendingEnrollment: headfwd.pendingEnrollment ? { expiresAt: headfwd.pendingEnrollment.expiresAt } : undefined,
    };
  }

  async claim(dto: HeadfwdClaimDto): Promise<HeadfwdClaimResponseDto> {
    const tokenHash = this.cryptoRepository.hashSha256(dto.enrollToken);
    const match = await this.userRepository.getByHeadfwdTokenHash(tokenHash);
    if (!match) {
      throw new BadRequestException('Invalid or expired enroll token');
    }

    const user = await this.userRepository.get(match.userId, {});
    if (!user) {
      throw new BadRequestException('User not found');
    }

    const metadata = await this.userRepository.getMetadata(match.userId);
    const headfwd = this.normalizeHeadfwdMetadata(metadata);
    const pending = headfwd.pendingEnrollment;

    if (!pending || pending.tokenHash !== tokenHash) {
      throw new BadRequestException('Invalid or expired enroll token');
    }

    const expiresAt = DateTime.fromISO(pending.expiresAt);
    if (!expiresAt.isValid || expiresAt < DateTime.now()) {
      headfwd.pendingEnrollment = undefined;
      await this.userRepository.upsertMetadata(match.userId, {
        key: UserMetadataKey.Headfwd,
        value: headfwd,
      });
      throw new BadRequestException('Enroll token expired');
    }

    const updatedDevice = this.buildDeviceBinding(dto);
    headfwd.devices = this.mergeDevice(headfwd.devices, updatedDevice);
    headfwd.pendingEnrollment = undefined;

    await this.userRepository.upsertMetadata(match.userId, {
      key: UserMetadataKey.Headfwd,
      value: headfwd,
    });

    const accessToken = await this.createSession(match.userId, dto);

    return {
      accessToken,
      user: {
        id: user.id,
        email: user.email,
        name: user.name,
      },
    };
  }

  private getHeadfwdConfig() {
    const ttl = Number.parseInt(process.env.HEADFWD_ENROLL_TTL || '', 10);
    const enrollTtlSeconds = Number.isFinite(ttl) && ttl > 0 ? ttl : DEFAULT_ENROLL_TTL_SECONDS;
    const headscaleUrl = process.env.HEADSCALE_URL || DEFAULT_HEADSCALE_URL;
    const loginServer = process.env.HEADSCALE_SERVER_URL || headscaleUrl;
    const headscaleUser = process.env.HEADSCALE_USER || process.env.HEADFWD_HEADSCALE_USER || DEFAULT_HEADSCALE_USER;

    return { enrollTtlSeconds, headscaleUrl, loginServer, headscaleUser };
  }

  private getHeadscaleAdapter(): HeadscaleAdapter {
    if (this.headscaleAdapter) {
      return this.headscaleAdapter;
    }

    const apiKey = process.env.HEADSCALE_API_KEY;
    const { headscaleUrl, loginServer } = this.getHeadfwdConfig();

    this.headscaleAdapter = apiKey
      ? new HeadscaleHttpAdapter(this.logger, headscaleUrl, apiKey, loginServer)
      : new HeadscaleCliAdapter(this.logger, loginServer);

    return this.headscaleAdapter;
  }

  private normalizeHeadfwdMetadata(
    metadata: UserMetadataItem[],
    pendingEnrollment?: HeadfwdPendingEnrollment,
  ): HeadfwdMetadata {
    const headfwdItem = metadata.find(
      (item): item is UserMetadataItem<UserMetadataKey.Headfwd> => item.key === UserMetadataKey.Headfwd,
    );

    const devices = Array.isArray(headfwdItem?.value?.devices) ? headfwdItem!.value.devices : [];
    const existingPending = headfwdItem?.value?.pendingEnrollment;

    return {
      devices,
      pendingEnrollment: pendingEnrollment || existingPending,
    };
  }

  private async resolveBaseUrl(request: Request): Promise<string> {
    const config = await this.getConfig({ withCache: false });
    const host = request.get('host');
    if (config.server.externalDomain) {
      return config.server.externalDomain;
    }
    if (host) {
      return `${request.protocol}://${host}`;
    }
    return request.protocol ? `${request.protocol}://localhost:2283` : 'http://localhost:2283';
  }

  private buildDeviceBinding(dto: HeadfwdClaimDto): HeadfwdDeviceBinding {
    const now = new Date().toISOString();

    return {
      deviceId: dto.device.deviceId,
      deviceName: dto.device.deviceName,
      deviceOS: dto.device.deviceOS,
      deviceType: dto.device.deviceType,
      appVersion: dto.device.appVersion,
      lastSeenAt: now,
    };
  }

  private mergeDevice(devices: HeadfwdDeviceBinding[], nextDevice: HeadfwdDeviceBinding): HeadfwdDeviceBinding[] {
    const matchIndex = devices.findIndex((device) => {
      if (nextDevice.deviceId && device.deviceId) {
        return device.deviceId === nextDevice.deviceId;
      }
      return device.deviceName && nextDevice.deviceName && device.deviceName === nextDevice.deviceName;
    });

    if (matchIndex === -1) {
      return [...devices, nextDevice];
    }

    const updated = [...devices];
    updated[matchIndex] = { ...updated[matchIndex], ...nextDevice };
    return updated;
  }

  private async createSession(userId: string, dto: HeadfwdClaimDto): Promise<string> {
    const token = this.cryptoRepository.randomBytesAsText(32);
    const tokenHashed = this.cryptoRepository.hashSha256(token);

    await this.sessionRepository.create({
      token: tokenHashed,
      deviceOS: dto.device.deviceOS,
      deviceType: dto.device.deviceType,
      appVersion: dto.device.appVersion ?? null,
      userId,
    });

    return token;
  }
}
