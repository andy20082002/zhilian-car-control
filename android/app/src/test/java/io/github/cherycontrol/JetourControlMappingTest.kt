package io.github.cherycontrol
import io.github.cheryvehiclesdk.*
import org.junit.Test
import org.junit.Assert.*
class JetourControlMappingTest {
 @Test fun allBasicsValidateAgainstCatalog() {
  Action.values().forEach {action->
   val (name,p)=JetourControlMapping.basic(action,24)
   try {CheryClient.validateControl(name,ControlCatalog.validated(name,p))} catch(e:Exception) {throw AssertionError(action.name,e)}
  }
 }
 @Test fun oppositeActionsRemainDistinct() {
  listOf(Action.LOCK to Action.UNLOCK,Action.START to Action.STOP,Action.CLOSE to Action.OPEN,Action.TAIL_OPEN to Action.TAIL_CLOSE,Action.AIR_ON to Action.AIR_OFF).forEach {(a,b)->assertNotEquals(JetourControlMapping.basic(a,24).second.toString(),JetourControlMapping.basic(b,24).second.toString())}
 }
}
