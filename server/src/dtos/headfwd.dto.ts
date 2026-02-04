import { ApiProperty, ApiPropertyOptional } from '@nestjs/swagger';
import { Type } from 'class-transformer';
import { IsDateString, IsNotEmpty, IsString, ValidateNested } from 'class-validator';
import { HeadfwdDeviceBinding } from 'src/types';
import { Optional } from 'src/validation';

export class HeadfwdEnrollDto {
  @ApiPropertyOptional({ description: 'Device name' })
  @IsString()
  @Optional()
  deviceName?: string;
}

export class HeadfwdEnrollResponseDto {
  @ApiProperty({ description: 'User ID' })
  userId!: string;

  @ApiProperty({ description: 'QR payload' })
  qrPayload!: string;

  @ApiProperty({ description: 'Enrollment expiration', format: 'date-time' })
  @IsDateString()
  expiresAt!: string;

  @ApiProperty({ description: 'Headscale login server URL' })
  loginServer!: string;
}

export class HeadfwdDeviceDto {
  @ApiPropertyOptional({ description: 'Headscale device ID' })
  @IsString()
  @Optional()
  deviceId?: string;

  @ApiPropertyOptional({ description: 'Device name' })
  @IsString()
  @Optional()
  deviceName?: string;

  @ApiPropertyOptional({ description: 'Device OS' })
  @IsString()
  @Optional()
  deviceOS?: string;

  @ApiPropertyOptional({ description: 'Device type' })
  @IsString()
  @Optional()
  deviceType?: string;

  @ApiPropertyOptional({ description: 'App version' })
  @IsString()
  @Optional()
  appVersion?: string;

  @ApiProperty({ description: 'Last seen', format: 'date-time' })
  @IsDateString()
  lastSeenAt!: string;
}

export class HeadfwdPendingEnrollmentDto {
  @ApiProperty({ description: 'Enrollment expiration', format: 'date-time' })
  @IsDateString()
  expiresAt!: string;
}

export class HeadfwdStatusResponseDto {
  @ApiProperty({ type: () => [HeadfwdDeviceDto] })
  @ValidateNested({ each: true })
  @Type(() => HeadfwdDeviceDto)
  devices!: HeadfwdDeviceDto[];

  @ApiPropertyOptional({ type: () => HeadfwdPendingEnrollmentDto })
  @ValidateNested()
  @Type(() => HeadfwdPendingEnrollmentDto)
  @Optional()
  pendingEnrollment?: HeadfwdPendingEnrollmentDto;
}

export class HeadfwdClaimDeviceDto {
  @ApiPropertyOptional({ description: 'Headscale device ID' })
  @IsString()
  @Optional()
  deviceId?: string;

  @ApiProperty({ description: 'Device name' })
  @IsString()
  @IsNotEmpty()
  deviceName!: string;

  @ApiProperty({ description: 'Device OS' })
  @IsString()
  @IsNotEmpty()
  deviceOS!: string;

  @ApiProperty({ description: 'Device type' })
  @IsString()
  @IsNotEmpty()
  deviceType!: string;

  @ApiPropertyOptional({ description: 'App version' })
  @IsString()
  @Optional()
  appVersion?: string;
}

export class HeadfwdClaimDto {
  @ApiProperty({ description: 'Enrollment token' })
  @IsString()
  @IsNotEmpty()
  enrollToken!: string;

  @ApiProperty({ type: () => HeadfwdClaimDeviceDto })
  @ValidateNested()
  @Type(() => HeadfwdClaimDeviceDto)
  device!: HeadfwdClaimDeviceDto;
}

export class HeadfwdClaimUserDto {
  @ApiProperty({ description: 'User ID' })
  id!: string;

  @ApiProperty({ description: 'User email' })
  email!: string;

  @ApiProperty({ description: 'User name' })
  name!: string;
}

export class HeadfwdClaimResponseDto {
  @ApiProperty({ description: 'Access token' })
  accessToken!: string;

  @ApiProperty({ type: () => HeadfwdClaimUserDto })
  @ValidateNested()
  @Type(() => HeadfwdClaimUserDto)
  user!: HeadfwdClaimUserDto;
}

export const mapHeadfwdDevice = (device: HeadfwdDeviceBinding): HeadfwdDeviceDto => ({
  deviceId: device.deviceId,
  deviceName: device.deviceName,
  deviceOS: device.deviceOS,
  deviceType: device.deviceType,
  appVersion: device.appVersion,
  lastSeenAt: device.lastSeenAt,
});
