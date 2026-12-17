package io.github.cherycontrol

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class GarageCacheTest {
    private val records=mutableMapOf<String,String>()
    private val cache=GarageCache(object: CredentialStore {
        override fun read(name: String)=records[name]
        override fun write(name: String,value: String?) {
            if(value==null) records.remove(name) else records[name]=value
        }
    })
    private val cars=listOf("A","B").map { JSONObject().put("vin",it) }
    private val state=JSONObject().put("doorLock","0")
    private fun save()=cache.save("chery","account",cars,"B",state)
    private fun target()=JSONObject().put("provider","chery").put("account","account")
        .put("vin","B").put("car",cars[1])

    @Test fun sameLoginGetsLastSelectedVehicleAndSnapshot() {
        save()
        val hit=cache.read("chery","account",null,null)!!
        assertEquals(2,hit.cars.size)
        assertEquals("B",hit.selected.getString("vin"))
        assertEquals("0",hit.snapshot.getString("doorLock"))
    }

    @Test fun changedAccountOrChannelCannotInheritGarage() {
        save()
        assertNull(cache.read("chery","other",null,target()))
        assertNull(cache.read("qq","account",null,target()))
        assertNull(cache.read("chery","",null,target()))
    }

    @Test fun restoredSelectionWinsWithoutCarryingOverAnotherSnapshot() {
        save()
        val hit=cache.read("chery","account","A",target())!!
        assertEquals("A",hit.selected.getString("vin"))
        assertEquals(0,hit.snapshot.length())
        assertNull(cache.read("chery","account","C",target()))
    }

    @Test fun upgradeUsesOnlyMatchingEncryptedTargetAndNoUnscopedState() {
        val hit=cache.read("chery","account",null,target())!!
        assertEquals("B",hit.selected.getString("vin"))
        assertEquals(0,hit.snapshot.length())
        assertNull(cache.read("chery","account",null,target().put("car",cars[0])))
        assertNull(cache.read("chery","account","A",target()))
    }

    @Test fun corruptRecordIsACacheMissAndLogoutAndEmptyListClearOldSelection() {
        save()
        records[records.keys.single()]="broken"
        assertNull(cache.read("chery","account",null,null))
        save()
        cache.clear("chery")
        assertNull(cache.read("chery","account",null,null))
        save()
        cache.save("chery","account",emptyList(),"",JSONObject())
        assertNull(cache.read("chery","account",null,null))
    }
}
