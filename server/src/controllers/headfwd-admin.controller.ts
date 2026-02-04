import { Body, Controller, Get, Param, Post, Req } from '@nestjs/common';
import { ApiTags } from '@nestjs/swagger';
import { Request } from 'express';
import { Endpoint, HistoryBuilder } from 'src/decorators';
import { HeadfwdEnrollDto, HeadfwdEnrollResponseDto, HeadfwdStatusResponseDto } from 'src/dtos/headfwd.dto';
import { ApiTag, Permission } from 'src/enum';
import { Authenticated } from 'src/middleware/auth.guard';
import { HeadfwdService } from 'src/services/headfwd.service';
import { UUIDParamDto } from 'src/validation';

@ApiTags(ApiTag.UsersAdmin)
@Controller('admin/users')
export class HeadfwdAdminController {
  constructor(private service: HeadfwdService) {}

  @Post(':id/headfwd/enroll')
  @Authenticated({ permission: Permission.AdminUserUpdate, admin: true })
  @Endpoint({
    summary: 'Create headfwd enrollment',
    description: 'Create a headfwd enrollment QR payload for a user.',
    history: new HistoryBuilder().added('v1').beta('v1').stable('v2'),
  })
  enrollHeadfwdAdmin(
    @Param() { id }: UUIDParamDto,
    @Body() dto: HeadfwdEnrollDto,
    @Req() request: Request,
  ): Promise<HeadfwdEnrollResponseDto> {
    return this.service.enroll(id, dto, request);
  }

  @Get(':id/headfwd')
  @Authenticated({ permission: Permission.AdminUserRead, admin: true })
  @Endpoint({
    summary: 'Retrieve headfwd status',
    description: 'Retrieve headfwd enrollment status for a user.',
    history: new HistoryBuilder().added('v1').beta('v1').stable('v2'),
  })
  getHeadfwdStatusAdmin(
    @Param() { id }: UUIDParamDto,
  ): Promise<HeadfwdStatusResponseDto> {
    return this.service.getStatus(id);
  }
}
