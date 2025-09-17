`timescale 1ns / 1ps

module processor(input logic clk, input logic rst); // acts as whole processor module 

        // 1. program counter 
        logic [31:0] pc, pc_next; 
   
        program_counter  PC (
            .clk(clk), 
            .rst(rst), 
            .pc_next(pc_next),
            .pc(pc)
        );
      
        // 2. instruction memory (word addressed) 
        logic [31:0] instr;
        
        instruction_memory IMEM (
            .rst(rst),  // just outputs invalid (all zero) instruction 
            .addr(pc), // pc dictates the address 
            .instr(instr)  // the instruction
        );
        
        // 2.5 gotta split this fetched instruction
        logic [6:0] OpCode;  
        logic [4:0] addr_rs1, addr_rs2, addr_rd;
        logic [2:0] funct3; 
        logic [6:0] funct7;
        
        assign OpCode = instr[6:0]; 
        assign addr_rd = instr[11:7];
        assign funct3 = instr[14:12]; 
        assign addr_rs1 = instr[19:15]; 
        assign addr_rs2 = instr[24:20]; 
        assign funct7 = instr[31:25];
        
        // Control unit for signal generation 
        logic RegWrite;
        logic ALUSrc;
        logic [1:0] ALUOp;
        
        logic MemWrite, MemRead, MemToReg; // data memory related stuff
        logic Jump, JumpSrc; 
        logic Branch;
        logic [1:0] rs1_sel;  // AUIPC + LUI + normal case
        
        main_control MCU (
                .OpCode(OpCode),
                .RegWrite(RegWrite), 
                .ALUSrc(ALUSrc), 
                .ALUOp(ALUOp),
                .MemWrite(MemWrite), 
                .MemRead(MemRead), 
                .MemToReg(MemToReg),
                .Jump(Jump),    
                .JumpSrc(JumpSrc),
                .Branch(Branch),
                .rs1_sel(rs1_sel)
        );
        
        // 3. register file, by now we have the control signal
        // to proceed with the data path
        logic [31:0] result;  // either ALUResult or dataR 
        
        logic [31:0] ALUResult; 
        logic [31:0] rs1, rs2; 
        
        // should the result go to register file or PC + 4, depending on Jump ?
        logic [31:0] pc_plus_4;
        logic [31:0] write_data_src; 

        assign pc_plus_4 = pc + 4; 
        
        mux_2x1 RESULT_OR_NEXT_INSTR_ADDR_MUX (
            .sel(Jump), 
            .a   (result), 
            .b   (pc_plus_4),  
            .out(write_data_src)  
        );
        
        register_file RF (
            .clk(clk), .rst(rst),
            .RegWrite(RegWrite),
            .addr_rs1(addr_rs1), 
            .addr_rs2(addr_rs2),  // in case of JAL and JALR (for learning), this output/reg is x (don't care), cause we reading imm20 (or 21)
            .addr_rd  (addr_rd),   // that 'ra' register for example
            .data (write_data_src),              // goes in here, comes from either the ALU/data memory or PC+4
            .rs1(rs1),
            .rs2(rs2)
        );
        
        // 4. Immediate generation: extend immediate (with this, we would be prepared 
        // to prompt our ALU into computing some useful stuff 
        logic [31:0] immExt; 
 
        immediate_generator IMM_GEN (
            .instr(instr),   //receives whole instruction 
            .immExt(immExt)
        );
        
        // 4.5. at this point, we have both the registers' values 
        // or the immediate value, just gotta MUX it. 
        logic [31:0] rs1_src, rs2_src;
        
        mux_2x1 REG_OR_IMM_MUX (
            .a(rs2), 
            .b(immExt),
            .sel(ALUSrc),
            .out(rs2_src)   // the value we get for rs2 
        );   
        
        // 5. the operands are ready for ALU, 
        // we need ALUControl signals to get our ALU to 
        // perform the desired operation 
        logic [3:0] ALUControl; 
        
        alu_control ALU_CTRL (
            .funct3(funct3), 
            .funct7(funct7), 
            .ALUOp(ALUOp), 
            .OpCode_bit6(OpCode[5]),         // to disable subtraction operation for I type instructions only.
            .ALUControl(ALUControl)
        );
        
        // the control signals are here, next we create the ALU, finally!
        // 6. ALU
        always_comb
        begin
            case (rs1_sel)  
                2'b00:  rs1_src = 32'b0;   // LUI 
                2'b01:  rs1_src = pc;      // AUIPC
                2'b10:  rs1_src = rs1;    //  normal case
                
                default:
                    rs1_src = 32'bz;  // reserved for future use 
                    
            endcase
        end
//        mux_2x1 PC_RS1 (
//            .a(pc),   // AUIPC 
//            .b(rs1),  // normal case
//            .sel(rs1_sel), 
//            .out(rs1_src)
//        );
        
        logic IsZero; // branching indicator

        alu     ALU (
            .rs1(rs1_src), 
            .rs2(rs2_src), // either immediate or rs2 itself from register file
            .ALUControl(ALUControl), 
            .data(ALUResult),    // goes to Register File
            .Zero(IsZero)
        );
        
        // NOTE: rs2_src is a bad name, chnage it. TODO
        
        // [deprecated comment] don't i need an adder here ? yes, cause now we at jumps 
        // we need support for either offsetting the PC with imm20 or PC+4, so a simple
        // mux will do 
        
        always_comb 
        begin 
        
            if (Jump) begin
                if (JumpSrc) pc_next = ALUResult;  // JALR
                else              pc_next = pc + rs2_src;   // JAL 
            end 
            else if (Branch) begin // beq operation 
                if (IsZero) 
                    pc_next = pc + immExt; 
                else 
                    pc_next = pc + 32'd4;
            end
            else pc_next = pc + 32'd4;
             
        end
        
        // 7. Now this "data" could either be 
        // the result from ALU or data from data memory effectively. 
        // so we need data memory followed by a 2x1 mux to 
        // select between both.
        
        logic [31:0] dataR;
        
        data_memory DMEM (
            .clk(clk), 
            .MemRd(MemRead), 
            .MemWr(MemWrite),
            .addr(ALUResult),   // data here is the computed address from ALU
            .dataW(rs2),            // in case of SW
            .funct3(funct3),      
            .dataR(dataR)          // data from memory, to be written to a register (LW)
        );
        
        // 8. Mux to propagate either the ALU result or 
        // the Memory data to the register file 
        
        mux_2x1 ALU_OR_MEM_OUT (
            .a(ALUResult), 
            .b(dataR), 
            .sel(MemToReg), 
            .out(result)                 // this result goes to another mux placed before RF
        );
        
endmodule
























// ....