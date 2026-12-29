import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles


@cocotb.test()
async def test_project(dut):
    dut._log.info("Start Pac-Man ASIC test")

    # Reloj de 25.175 MHz (~40 ns de periodo)
    clock = Clock(dut.clk, 40, units="ns")
    cocotb.start_soon(clock.start())

    # Estado inicial y Reset
    dut.ena.value = 1
    dut.ui_in.value = 0
    dut.uio_in.value = 0
    dut.rst_n.value = 0
    await ClockCycles(dut.clk, 10)
    dut.rst_n.value = 1

    # Dejar correr algunos ciclos de escaneo VGA y probar movimiento
    await ClockCycles(dut.clk, 100)
    dut.ui_in.value = 8  # Presionar botón Derecha (ui_in[3])
    await ClockCycles(dut.clk, 100)
