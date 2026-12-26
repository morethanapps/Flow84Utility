"""Bounded OE915 Thumb experiments on a simulated board. No hardware access."""
from reference import image
from emulator import Board
from unicorn import Uc, UC_ARCH_ARM, UC_MODE_ARM
from unicorn.arm_const import UC_ARM_REG_R5, UC_ARM_REG_R6, UC_ARM_REG_SP, UC_ARM_REG_PC

CLOCK, TIMER, STATE = 0x82601c, 0x4002e4, 0x4002f0
MODE, KEY, MASK, OFF = 0x401260, 0x40039f, 0xfffffff, 0xf0000000

class Stock(Board):
    def __init__(self, data):
        self.uc = Uc(UC_ARCH_ARM, UC_MODE_ARM)
        for base, size in [(0,0x40000),(0x400000,0x10000),(0x800000,0x30000)]:
            self.uc.mem_map(base,size)
        self.write(0x2000,data[0x2000:])
        self.write(0x400020,self.read(0x23bac,0x7b8))
        self.write(0x401c34,self.read(0x22cc0,0x420))
        self.calls = self.instructions = self.max_instructions = 0

    def segment(self, start, end):
        self.uc.reg_write(UC_ARM_REG_SP,0x40f000)
        self.uc.emu_start(start|1,end,count=10000)
        assert self.uc.reg_read(UC_ARM_REG_PC)==end

for minutes in (10,30,60,120,240):
    board=Stock(image(minutes))
    ticks=minutes*192000
    for now in (100,MASK-10):
        board.w32(CLOCK,now)
        board.call(0x15d34)
        deadline=now+ticks
        if deadline>MASK:
            deadline-=MASK  # stock subtracts MASK, not MASK + 1
        assert board.u32(TIMER)==deadline
        board.w32(TIMER,0)
        board.segment(0x202f6,0x202fe)
        assert board.u32(TIMER)==deadline
        board.w32(CLOCK,deadline-1)
        assert board.call(0x1cffc,TIMER)==0
        board.w32(CLOCK,deadline)
        assert board.call(0x1cffc,TIMER)==1 and board.u32(TIMER)==OFF
        assert board.call(0x1cffc,TIMER)==0
    board.w32(CLOCK,100)
    board.write(MODE,b'\x02')
    board.write(STATE,b'\x02')
    board.write(0x400340,b'\x00')
    board.write(0x400372,b'\x00')
    board.call(0x15d34)
    board.segment(0x20108,0x202f0)  # real ARM switch helper at 0x154fc
    board.w32(CLOCK,99+ticks)
    board.call(0x1baec)
    assert board.read(STATE,1)==b'\x02'
    board.w32(CLOCK,100+ticks)
    board.call(0x1baec)
    assert board.read(STATE,1)==b'\x00'
    board.segment(0x20108,0x2057c)
    # The guard consumes the expired timer but prevents the state transition.
    board.write(STATE,b'\x02')
    board.write(0x400340,b'\x01')
    board.w32(TIMER,100+ticks)
    board.call(0x1baec)
    assert board.read(STATE,1)==b'\x02' and board.u32(TIMER)==OFF
    board.w32(TIMER,100+ticks)
    board.segment(0x1c3ee,0x1c40a)
    assert board.u32(TIMER)==OFF
    board.w32(CLOCK,500)
    board.uc.reg_write(UC_ARM_REG_R6,MODE)
    board.write(MODE+14,b'\x00')
    for value in (1,0):
        board.w32(0x401aec,value)
        board.w32(0x401ad4,1)
        board.uc.reg_write(UC_ARM_REG_R5,0)
        board.uc.reg_write(UC_ARM_REG_R6,0)
        board.segment(0x1bf88,0x1bfce)
        assert board.read(KEY,1)==bytes([value])
        board.w32(TIMER,77)
        board.uc.reg_write(UC_ARM_REG_R6,MODE)
        board.segment(0x2036a,0x20380)
        assert board.u32(TIMER)==(500+ticks if value else 77)
    board.write(MODE+14,b'\x01')
    board.segment(0x2036a,0x20380)
    assert board.u32(TIMER)==500+ticks
    print(minutes,'min: loads, wrap, expiration, dispatch 2 -> 0, guard, key and secondary reset OK')
