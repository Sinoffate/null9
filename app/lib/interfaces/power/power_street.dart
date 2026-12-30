import 'package:flutter/widgets.dart';

import 'part.dart';
import 'power_look.dart';
import 'power_people.dart' show white;

/// The street, in a box of [streetBox].
List<Part> streetParts(StreetLook s) => [
  Part(
    'M220 330C200 290 250 270 280 280C290 230 370 220 400 256C440 226 500 240 510 280C560 262 610 280 600 330Z',
    fill: s.cloud,
  ),
  Part(
    'M250 330C260 306 300 300 330 312C360 290 410 296 430 314C470 296 540 300 560 330Z',
    fill: s.cloudShade,
  ),
  Part(
    'M640 200C650 176 690 170 710 188C740 166 790 176 796 200Z',
    fill: s.cloud,
  ),
  Part(
    'M400 336V300H424V286H446V304H470V280H498V300H520V290H548V306H580V336Z',
    fill: s.far,
  ),
  Part(
    'M400 336C410 316 430 318 438 330C450 316 470 320 476 336Z',
    fill: s.tree,
    line: s.line,
    width: 1,
  ),
  Part('M0 170L150 236V400H0Z', fill: s.house, line: s.line, width: 2),
  Part('M150 236L250 262V360H150Z', fill: s.houseShade, line: s.line, width: 2),
  Part(
    'M-10 178L-10 120L120 176L272 268L150 244Z',
    fill: s.roof,
    line: s.line,
    width: 2,
  ),
  Part('M252 288L330 296V350H252Z', fill: s.house, line: s.line, width: 1.6),
  Part(
    'M330 296L362 302V344H330Z',
    fill: s.houseShade,
    line: s.line,
    width: 1.6,
  ),
  Part(
    'M240 292L284 262L344 270L372 304L330 298Z',
    fill: s.roof,
    line: s.line,
    width: 1.6,
  ),
  Part('M186 280L226 286V318L186 316Z', fill: s.glass, line: s.line, width: 2),
  Part('M206 283V317', line: s.line, width: 1.6),
  Part(
    'M274 306L300 308V326L274 326Z',
    fill: s.glass,
    line: s.line,
    width: 1.4,
  ),
  Part('M952 110L770 214V400H952Z', fill: s.house, line: s.line, width: 2),
  Part('M770 214L690 250V360H770Z', fill: s.houseShade, line: s.line, width: 2),
  Part(
    'M960 70L960 134L770 226L676 258L752 192Z',
    fill: s.roof,
    line: s.line,
    width: 2,
  ),
  Part('M690 290L610 298V350H690Z', fill: s.house, line: s.line, width: 1.6),
  Part(
    'M704 296L620 302L596 304L632 272L694 262Z',
    fill: s.roof,
    line: s.line,
    width: 1.6,
  ),
  Part('M812 232L884 198V262L812 282Z', fill: s.glass, line: s.line, width: 2),
  Part('M848 215V272M812 257L884 230', line: s.line, width: 1.6),
  Part(
    'M640 310L664 308V328L640 328Z',
    fill: s.glass,
    line: s.line,
    width: 1.4,
  ),
  Part('M0 330L390 336L390 352L0 470Z', fill: s.wall, line: s.line, width: 2),
  Part(
    'M0 352L390 340M0 392L390 345M0 432L390 349M60 332V452M130 333V431M190 334V413M240 334V398M284 335V384M322 335V373',
    line: s.wallShade,
    width: 2,
  ),
  Part(
    'M952 330L580 336L580 352L952 470Z',
    fill: s.wallShade,
    line: s.line,
    width: 2,
  ),
  Part(
    'M952 372L580 342M952 420L580 347M880 332V447M806 333V424M740 334V403M690 335V388M646 335V374',
    line: s.line,
    width: 0.8,
  ),
  Part(
    'M390 352L580 352L952 470V536H0V470Z',
    fill: s.road,
    line: s.line,
    width: 2,
  ),
  Part('M580 352L952 470V536H700C700 460 640 400 520 352Z', fill: s.roadShade),
  Part(
    'M478 362L486 362L500 400L486 400ZM484 412L502 412L524 470L494 470ZM496 484L528 484L548 536L502 536Z',
    fill: s.mark,
  ),
  Part('M390 352L0 494', line: s.mark, width: 6),
  Part('M556 176H566V352H556Z', fill: s.pole, line: s.line, width: 1.4),
  Part('M532 196H590M536 212H586', line: s.line, width: 3),
  Part('M408 226H415V350H408Z', fill: s.pole, line: s.line, width: 1.2),
  Part('M394 238H429', line: s.line, width: 2.4),
  Part(
    'M561 196C500 226 450 238 411 238M561 212C500 238 450 246 411 244',
    line: s.line,
    width: 1.4,
  ),
  Part('M296 0H316V440H296Z', fill: s.pole, line: s.line, width: 2.2),
  Part('M308 0H316V440H308Z', fill: s.poleShade),
  Part('M792 0H812V452H792Z', fill: s.pole, line: s.line, width: 2.2),
  Part('M804 0H812V452H804Z', fill: s.poleShade),
  Part(
    'M236 28H376V38H236ZM236 78H376V88H236ZM236 128H376V138H236ZM236 178H376V188H236ZM732 28H872V38H732ZM732 78H872V88H732ZM732 128H872V138H732ZM732 178H872V188H732Z',
    fill: s.poleShade,
    line: s.line,
    width: 1.6,
  ),
  Part(
    'M246 18H254V28H246ZM356 18H364V28H356ZM246 68H254V78H246ZM356 68H364V78H356ZM742 18H750V28H742ZM854 18H862V28H854ZM742 68H750V78H742ZM854 68H862V78H854Z',
    fill: s.house,
    line: s.line,
    width: 1.4,
  ),
  Part(
    'M820 206C820 198 864 198 864 206V268C864 276 820 276 820 268Z',
    fill: s.pole,
    line: s.line,
    width: 2,
  ),
  Part(
    'M850 201C860 202 864 204 864 206V268C864 272 858 273 850 274Z',
    fill: s.poleShade,
  ),
  Part('M820 216C830 222 854 222 864 216', line: s.line, width: 1.6),
  Part(
    'M296 300H270V350H296Z',
    fill: PowerLook.machine,
    line: s.line,
    width: 2,
  ),
  Part(
    'M277 308H289M277 318H289M277 328H289M277 338H286',
    line: white,
    width: 2.4,
  ),
  Part(
    'M312 230C400 300 640 300 792 230M316 250C420 330 660 320 792 252M812 240C870 280 910 290 952 292M296 236C200 280 80 290 0 284M842 274C850 320 830 350 812 380',
    line: s.line,
    width: 2.2,
  ),
];

const streetBox = Size(952, 536);
