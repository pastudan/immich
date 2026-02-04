import { Body, Controller, Post } from '@nestjs/common';
import { ApiTags } from '@nestjs/swagger';
import { Endpoint, HistoryBuilder } from 'src/decorators';
import { HeadfwdClaimDto, HeadfwdClaimResponseDto } from 'src/dtos/headfwd.dto';
import { ApiTag } from 'src/enum';
import { HeadfwdService } from 'src/services/headfwd.service';

@ApiTags(ApiTag.Authentication)
@Controller('headfwd')
export class HeadfwdController {
  constructor(private service: HeadfwdService) {}

  @Post('claim')
  @Endpoint({
    summary: 'Claim headfwd enrollment',
    description: 'Claim a headfwd enrollment token and create an Immich session.',
    history: new HistoryBuilder().added('v1').beta('v1').stable('v2'),
  })
  claimHeadfwd(@Body() dto: HeadfwdClaimDto): Promise<HeadfwdClaimResponseDto> {
    return this.service.claim(dto);
  }
}
