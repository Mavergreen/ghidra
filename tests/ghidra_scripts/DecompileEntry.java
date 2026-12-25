// spec: tests/smoke-mavericks.sh
import ghidra.app.decompiler.DecompInterface;
import ghidra.app.decompiler.DecompileResults;
import ghidra.app.script.GhidraScript;
import ghidra.program.model.address.AddressIterator;
import ghidra.program.model.listing.Function;
import ghidra.program.model.listing.FunctionIterator;
import ghidra.program.model.symbol.Symbol;
import ghidra.program.model.symbol.SymbolTable;

public class DecompileEntry extends GhidraScript {

	@Override
	public void run() throws Exception {
		Function function = entryFunction();
		if (function == null) {
			fail("the program has no function");
		}
		DecompInterface decompiler = new DecompInterface();
		try {
			if (!decompiler.openProgram(currentProgram)) {
				fail("cannot open the program: " + decompiler.getLastMessage());
			}
			DecompileResults results = decompiler.decompileFunction(function, 60, monitor);
			if (!results.decompileCompleted()) {
				fail("decompile of " + function.getName() + " did not complete: " +
					results.getErrorMessage());
			}
			String c = results.getDecompiledFunction().getC();
			if (!c.contains("{")) {
				fail("decompile of " + function.getName() + " gave no C body");
			}
			println("DECOMPILED-OK " + c.length() + " " + function.getName() + " at " +
				function.getEntryPoint());
		}
		finally {
			decompiler.dispose();
		}
	}

	// spec: Ghidra_12.2_build, Ghidra/Features/Base/src/main/java/ghidra/app/util/opinion/
	//       MachoProgramBuilder.java, processEntryPoint(): the Mach-O loader labels the program's
	//       entry point (LC_MAIN, LC_UNIXTHREAD or LC_THREAD) "entry" and adds it as an external entry point,
	//       as it adds every export; so the label picks it out, and the others are the fallback.
	private Function entryFunction() {
		SymbolTable symbols = currentProgram.getSymbolTable();
		for (Symbol symbol : symbols.getGlobalSymbols("entry")) {
			if (symbols.isExternalEntryPoint(symbol.getAddress())) {
				Function function = getFunctionAt(symbol.getAddress());
				if (function != null) {
					return function;
				}
			}
		}
		AddressIterator entries = symbols.getExternalEntryPointIterator();
		while (entries.hasNext()) {
			Function function = getFunctionAt(entries.next());
			if (function != null) {
				return function;
			}
		}
		FunctionIterator functions = currentProgram.getFunctionManager().getFunctions(true);
		return functions.hasNext() ? functions.next() : null;
	}

	private void fail(String message) {
		println("DECOMPILED-FAIL " + message);
		throw new IllegalStateException(message);
	}
}
