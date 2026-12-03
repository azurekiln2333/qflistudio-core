import UIAbility from '@ohos.app.ability.UIAbility';
import {
  createInteropReceiverHost,
  InteropReceiverHost,
  ReceiverPorts,
} from '../interop/shared/core/index';
import { requireAllReceiverModules } from '../receiver_compile_roots';

// No platform adapter or fake ports are created here. This is a real Ability
// source root so the ArkTS compiler must follow the production factory import.
export default class CompileContractAbility extends UIAbility {
  onCreate(): void {
    requireAllReceiverModules();
  }

  createHost(ports: ReceiverPorts): InteropReceiverHost {
    return createInteropReceiverHost(ports);
  }
}
