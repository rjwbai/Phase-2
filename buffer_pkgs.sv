package buffer_pkgs;

    typedef enum logic [3:0] {NA, ADD, SUB, ANDD, ORR, RSHIFT, LSHIFT, SLTIU} ALUCTRL;
    typedef enum logic [3:0] {NOFUNC, ALU, MEM, BRANCH} FUNCU;
    typedef enum logic {BHW, WORD} MEMDATATYPE;
    typedef enum logic {STORE, LOAD} LOADSTORE;

    typedef struct packed { //just datatype
        logic [31:0] instr;
        logic [31:0] pc;
    } fetch_t;

    typedef struct packed {
        logic [31:0] pc;
        logic [4:0] rs1;
        logic rs1Used;
        logic [4:0] rs2;
        logic rs2Used;
        logic [4:0] rd;
        logic rdUsed;
        logic [31:0] imm;
        logic immUsed;
        logic spec; //for speculative instructions
        logic lsType; //1 = load/store word, 0 = load byte unsigned/store halfword
        logic loadStore; //1 = load, 0 = store
        logic branch;
        logic jump;
        
        //change size as needed
        logic [3:0] aluop; //change if more than 15 diff alu instructions 
        logic [3:0] funcU; //change if more than 15 diff func u's
    } decode_t;
    
    typedef struct packed {
        logic [4:0] rs1;
        logic [4:0] rs2;
        logic [4:0] rd;
        logic [4:0] old_rd;
        logic [3:0] ROB_tag;
        logic [3:0] ROB_tag_clone;
        logic [31:0] pc;
        logic [6:0] opcode;
        logic [31:0] imm;
        logic imm_used;
        logic rd_used;
        logic [3:0] aluop;
        logic [3:0] funcU;
        logic [1:0] load_store_type;
        logic speculative;
        logic jump;
        logic branch;
    }rename_t;
    
    typedef struct packed{
        logic [4:0] rs1;
        logic [4:0] rs2;
        logic [4:0] rd;
        logic [4:0] old_rd;
        logic [3:0] ROB_tag;
        logic [3:0] ROB_tag_clone;
        logic [31:0] pc;
        logic [6:0] opcode;
        logic [31:0] imm;
        logic imm_used;
        logic rd_used;
        logic [3:0] aluop;
        logic [3:0] funcU;
        logic [1:0] load_store_type;
        logic speculative;
        logic jump;
        logic branch;
        logic [31:0] rs1_val;
        logic [31:0] rs2_val;
    }dispatch_t;

endpackage